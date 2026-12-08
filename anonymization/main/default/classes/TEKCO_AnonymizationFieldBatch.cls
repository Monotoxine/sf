/**
 * @description Field-level anonymization of one object
 */
public without sharing class TEKCO_AnonymizationFieldBatch implements Database.Batchable<SObject>, Database.Stateful {

    public static final Integer DEFAULT_BATCH_SIZE = 200;

    private String objectApiName;
    private TEKCO_AnonymizationRunContext ctx;

    private List<String>    validFieldConfigDevNames = new List<String>();
    private Map<Id, String> recordTypeDevNameById    = new Map<Id, String>();

    private Integer      recordsProcessed = 0;
    private Integer      recordsFailed    = 0;
    private List<String> errors           = new List<String>();
    private Boolean      aborted          = false;

    public TEKCO_AnonymizationFieldBatch(String objectApiName, TEKCO_AnonymizationRunContext ctx) {
        this.objectApiName = objectApiName;
        this.ctx           = ctx;
    }

    public Database.QueryLocator start(Database.BatchableContext bc) {
        if (!TEKCO_AnonymizationChainRunner.assertSandboxOrClose(ctx.auditLogId, ctx.bypassSnapshot)) {
            aborted = true;
            return Database.getQueryLocator(TEKCO_AnonymizationScopeQueryBuilder.EMPTY_LOCATOR_QUERY);
        }

        try {
            List<String> devNames = ctx.configDevNamesFor(objectApiName);
            List<TEKCO_AnonymizationFieldConfig__mdt> startConfigs =
                TEKCO_AnonymizationConfigSelector.loadFieldConfigsByDevNames(devNames);

            TEKCO_AnonymizationScopeQueryBuilder.FieldSelection selection =
                TEKCO_AnonymizationScopeQueryBuilder.buildFieldSelection(
                    objectApiName, startConfigs, TEKCO_AnonymizationConfigSelector.buildPatternMap()
                );
            TEKCO_AnonymizationRunContext.appendCapped(errors, selection.errors);
            validFieldConfigDevNames = TEKCO_AnonymizationConfigSelector.toDevNames(selection.validConfigs);

            if (selection.validConfigs.isEmpty()) {
                return Database.getQueryLocator(TEKCO_AnonymizationScopeQueryBuilder.EMPTY_LOCATOR_QUERY);
            }

            if (selection.needsRecordTypeId) {
                recordTypeDevNameById = TEKCO_AnonymizationOrgConfigService.recordTypeDevNamesById(objectApiName);
            }

            List<String> selectedBrands = ctx.selectedBrands;
            List<Id>     recordIds      = ctx.recordIdsFor(objectApiName);

            String soqlQuery = ctx.byId
                ? TEKCO_AnonymizationScopeQueryBuilder.buildByIdScopeQuery(
                      objectApiName, selection.fields, 'recordIds'
                  )
                : TEKCO_AnonymizationScopeQueryBuilder.buildFieldScopeQuery(
                      objectApiName,
                      selection.fields,
                      selectedBrands,
                      ctx.recordTypeSelection(),
                      startConfigs,
                      ctx.additionalFilterFor(objectApiName)
                  );

            return Database.getQueryLocator(soqlQuery);
        } catch (Exception e) {
            errors.add(TEKCO_AnonymizationRunContext.QUERY_FAILED + objectApiName + ': ' + e.getMessage());
            return Database.getQueryLocator(TEKCO_AnonymizationScopeQueryBuilder.EMPTY_LOCATOR_QUERY);
        }
    }

    public void execute(Database.BatchableContext bc, List<SObject> scope) {
        TEKCO_AnonymizationExecuteService.ExecuteResult result =
            TEKCO_AnonymizationExecuteService.executeFieldAnonymization(
                scope,
                TEKCO_AnonymizationConfigSelector.loadFieldConfigsByDevNames(validFieldConfigDevNames),
                TEKCO_AnonymizationConfigSelector.buildPatternMap(),
                recordTypeDevNameById
            );
        recordsProcessed += result.recordsProcessed;
        recordsFailed    += result.recordsFailed;
        TEKCO_AnonymizationRunContext.appendCapped(errors, result.errors);
    }

    public void finish(Database.BatchableContext bc) {
        if (aborted) return;

        ctx.addProcessed(recordsProcessed);
        TEKCO_AnonymizationChainRunner.endStep(bc.getJobId(), objectApiName, ctx, errors, recordsFailed);
    }
}
