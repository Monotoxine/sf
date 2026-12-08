/**
 * @description Deletes the ContentDocuments linked to a set of parent records, for both chains.
 */
public without sharing class TEKCO_ContentDocumentBatch implements Database.Batchable<SObject>, Database.Stateful {

    public static Integer batchSizeFor(Boolean byId) {
        return byId == true ? 100 : 500;
    }

    private String configDevName;
    private TEKCO_AnonymizationRunContext ctx;

    private Integer      recordsDeleted = 0;
    private Integer      recordsFailed  = 0;
    private List<String> errors         = new List<String>();
    private Boolean      aborted        = false;

    public TEKCO_ContentDocumentBatch(String configDevName, TEKCO_AnonymizationRunContext ctx) {
        this.configDevName = configDevName;
        this.ctx           = ctx;
    }

    public Database.QueryLocator start(Database.BatchableContext bc) {
        if (!TEKCO_AnonymizationChainRunner.assertSandboxOrClose(ctx.auditLogId, ctx.bypassSnapshot)) {
            aborted = true;
            return Database.getQueryLocator(TEKCO_AnonymizationScopeQueryBuilder.EMPTY_LOCATOR_QUERY);
        }

        TEKCO_AnonymizationFieldConfig__mdt config =
            TEKCO_AnonymizationConfigSelector.configByDevName(configDevName);
        if (config == null || String.isBlank(config.TEKCO_ObjectApiName__c)) {
            errors.add('ContentDocument config not found, skipped: ' + configDevName);
            return Database.getQueryLocator(TEKCO_AnonymizationScopeQueryBuilder.EMPTY_LOCATOR_QUERY);
        }

        String objectApiName = config.TEKCO_ObjectApiName__c;
        if (!TEKCO_AnonymizationOrgConfigService.hasObject(objectApiName)) {
            errors.add(TEKCO_AnonymizationRunContext.OBJECT_NOT_FOUND + objectApiName);
            return Database.getQueryLocator(TEKCO_AnonymizationScopeQueryBuilder.EMPTY_LOCATOR_QUERY);
        }

        try {
            List<Id> recordIds = ctx.recordIdsFor(objectApiName);

            String soqlQuery = ctx.byId
                ? TEKCO_AnonymizationScopeQueryBuilder.buildByIdScopeQuery(
                      objectApiName, new Set<String>{ 'Id' }, 'recordIds'
                  )
                : TEKCO_AnonymizationScopeQueryBuilder.buildContentDocScopeQuery(
                      objectApiName,
                      ctx.selectedBrands,
                      ctx.recordTypeSelection(),
                      new List<TEKCO_AnonymizationFieldConfig__mdt>{ config },
                      ctx.additionalFilterFor(objectApiName)
                  );

            return Database.getQueryLocator(soqlQuery);
        } catch (Exception e) {
            errors.add(TEKCO_AnonymizationRunContext.QUERY_FAILED + objectApiName + ': ' + e.getMessage());
            return Database.getQueryLocator(TEKCO_AnonymizationScopeQueryBuilder.EMPTY_LOCATOR_QUERY);
        }
    }

    public void execute(Database.BatchableContext bc, List<SObject> scope) {
        Set<Id> parentIds = new Set<Id>();
        for (SObject record : scope) parentIds.add(record.Id);

        TEKCO_AnonymizationRunContext.DeleteOutcome outcome =
            TEKCO_ContentDocumentDeleteService.deleteForParentIds(parentIds);

        recordsDeleted += outcome.recordsDeleted;
        recordsFailed  += outcome.recordsFailed;
        TEKCO_AnonymizationRunContext.appendCapped(errors, outcome.errors);
    }

    public void finish(Database.BatchableContext bc) {
        if (aborted) return;

        ctx.addDocumentsDeleted(recordsDeleted);
        TEKCO_AnonymizationChainRunner.endStep(
            bc.getJobId(), 'ContentDocument (' + configDevName + ')', ctx, errors, recordsFailed
        );
    }
}
