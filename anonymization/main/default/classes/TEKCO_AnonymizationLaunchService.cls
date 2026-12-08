public with sharing class TEKCO_AnonymizationLaunchService {

    public class LaunchRequest {
        /** false = scoped by criteria, true = scoped by an explicit ID list. */
        public Boolean byId = false;
        /** Objects to process, in the order they should be processed. */
        public List<String> objectApiNames = new List<String>();
        /** By Criteria only. Empty = every brand. */
        public List<String> selectedBrands = new List<String>();
        /** By Criteria only. Null or empty = every record type. */
        public List<String> selectedRecordTypes;
        /** By ID only. */
        public Map<String, List<Id>> recordIdsByObject = new Map<String, List<Id>>();
        /** Config keys the user unticked — see TEKCO_AnonymizationConfigSelector.configKey(). */
        public Set<String> excludedFieldKeys = new Set<String>();
        public Set<String> disabledHistoryFieldKeys = new Set<String>();
        /** Audit log display values. */
        public String brandFilterLabel;
        public String objectsLabel;
        /** Thrown when the resolved scope turns out to have nothing to do. */
        public String nothingToDoMessage;
    }

    public static Id launchByCriteria(
        List<String> selectedBrands,
        List<String> selectedObjects,
        List<String> excludedFields,
        List<String> selectedRecordTypes,
        List<String> disabledHistoryFields
    ) {
        List<String> objectApiNames = TEKCO_AnonymizationGuard.requireConfiguredObjects(selectedObjects);
        if (objectApiNames.isEmpty()) {
            throw TEKCO_AnonymizationGuard.rejection(
                'No active field configurations found. Check TEKCO_AnonymizationFieldConfig__mdt records.'
            );
        }

        LaunchRequest request = new LaunchRequest();
        request.byId                = false;
        request.objectApiNames      = objectApiNames;
        request.selectedBrands      = selectedBrands != null ? selectedBrands : new List<String>();
        request.selectedRecordTypes = selectedRecordTypes;
        if (excludedFields        != null) request.excludedFieldKeys.addAll(excludedFields);
        if (disabledHistoryFields != null) request.disabledHistoryFieldKeys.addAll(disabledHistoryFields);
        request.brandFilterLabel    = labelFor(selectedBrands);
        request.objectsLabel        = String.join(objectApiNames, ', ');
        request.nothingToDoMessage  = 'No active field configurations found for selected scope.';
        return launch(request);
    }

    public static Id launchByIds(
        TEKCO_AnonymizationByIdScopeService.Scope scope,
        List<String> excludedFields,
        List<String> noHistoryFields
    ) {
        Map<String, List<Id>> allIdsByObject = scope.allIdsByObject();
        if (allIdsByObject.isEmpty()) {
            throw TEKCO_AnonymizationGuard.rejection(
                'No active anonymization configurations found for the provided records.'
            );
        }
        Integer resolvedCount = scope.totalRecords();
        TEKCO_AnonymizationGuard.assertByIdSize(resolvedCount);

        LaunchRequest request = new LaunchRequest();
        request.byId              = true;
        request.objectApiNames    = new List<String>(allIdsByObject.keySet());
        request.recordIdsByObject = allIdsByObject;
        if (excludedFields  != null) request.excludedFieldKeys.addAll(excludedFields);
        if (noHistoryFields != null) request.disabledHistoryFieldKeys.addAll(noHistoryFields);
        request.brandFilterLabel   = TEKCO_AnonymizationAuditService.byIdFilterLabel(resolvedCount);
        request.objectsLabel       = String.join(request.objectApiNames, ', ');
        request.nothingToDoMessage = 'No active field configurations found for the provided records.';
        return launch(request);
    }

    public static Id launch(LaunchRequest request) {
        TEKCO_AnonymizationGuard.assertIsSandbox();
        TEKCO_AnonymizationGuard.assertNoRunInProgress();

        List<TEKCO_AnonymizationFieldConfig__mdt> scopedConfigs = loadScopedConfigs(request);

        List<TEKCO_AnonymizationFieldConfig__mdt> retained =
            new List<TEKCO_AnonymizationFieldConfig__mdt>();
        List<TEKCO_AnonymizationFieldConfig__mdt> contentDocConfigs =
            new List<TEKCO_AnonymizationFieldConfig__mdt>();
        List<TEKCO_AnonymizationFieldConfig__mdt> historyConfigs =
            new List<TEKCO_AnonymizationFieldConfig__mdt>();

        List<TEKCO_AnonymizationFieldConfig__mdt> fieldConfigs = new List<TEKCO_AnonymizationFieldConfig__mdt>();
        for (TEKCO_AnonymizationFieldConfig__mdt config
                : TEKCO_AnonymizationConfigSelector.withoutExcluded(scopedConfigs, request.excludedFieldKeys)) {
            if (!request.byId) retained.add(config);
            if (TEKCO_AnonymizationPatternService.isContentDocPattern(config.TEKCO_PatternType__c)) {
                contentDocConfigs.add(config);
                continue;
            }
            fieldConfigs.add(config);
            if (config.TEKCO_DeleteHistory__c
                    && !request.disabledHistoryFieldKeys.contains(TEKCO_AnonymizationConfigSelector.configKey(config))) {
                historyConfigs.add(config);
            }
        }
        Map<String, List<TEKCO_AnonymizationFieldConfig__mdt>> configsByObject =
            TEKCO_AnonymizationConfigSelector.byObject(fieldConfigs);
        Map<String, List<TEKCO_AnonymizationFieldConfig__mdt>> retainedByObject =
            TEKCO_AnonymizationConfigSelector.byObject(retained);

        Map<String, String> additionalFiltersByObject = new Map<String, String>();
        List<TEKCO_AnonymizationFieldConfig__mdt> retainedFilterConfigs =
            new List<TEKCO_AnonymizationFieldConfig__mdt>();
        for (String objectApiName : retainedByObject.keySet()) {
            List<TEKCO_AnonymizationFieldConfig__mdt> objectRetained =
                retainedByObject.get(objectApiName);
            String combined =
                TEKCO_AnonymizationScopeQueryBuilder.combineAdditionalFilters(objectRetained);
            if (combined != null) {
                additionalFiltersByObject.put(objectApiName, combined);
                retainedFilterConfigs.addAll(objectRetained);
            }
        }

        List<String> fieldObjects = new List<String>();
        Map<String, List<String>> configDevNamesByObject = new Map<String, List<String>>();
        for (String objectApiName : request.objectApiNames) {
            if (!configsByObject.containsKey(objectApiName)) continue;
            fieldObjects.add(objectApiName);
            configDevNamesByObject.put(
                objectApiName,
                TEKCO_AnonymizationConfigSelector.toDevNames(configsByObject.get(objectApiName))
            );
        }

        Map<String, List<String>> historyDevNamesByObject = new Map<String, List<String>>();
        Map<String, List<TEKCO_AnonymizationFieldConfig__mdt>> historyByObject =
            TEKCO_AnonymizationConfigSelector.byObject(historyConfigs);
        for (String objectApiName : historyByObject.keySet()) {
            historyDevNamesByObject.put(
                objectApiName, TEKCO_AnonymizationConfigSelector.toDevNames(historyByObject.get(objectApiName))
            );
        }

        if (fieldObjects.isEmpty() && contentDocConfigs.isEmpty()) {
            throw TEKCO_AnonymizationGuard.rejection(request.nothingToDoMessage);
        }

        TEKCO_AnonymizationChainRunner.recoverAbandonedRuns();
        TEKCO_AnonymizationBypassService.BypassSnapshot bypassSnapshot =
            TEKCO_AnonymizationBypassService.activate();

        try {
            Id auditLogId = TEKCO_AnonymizationAuditService.open(
                request.byId, request.brandFilterLabel, request.objectsLabel,
                TEKCO_AnonymizationBypassService.serialize(bypassSnapshot)
            );

            TEKCO_AnonymizationRunContext ctx = buildContext(
                request, auditLogId, bypassSnapshot, scopedConfigs,
                configDevNamesByObject, historyDevNamesByObject, additionalFiltersByObject,
                retainedFilterConfigs
            );
            planSteps(ctx, fieldObjects, contentDocConfigs, historyDevNamesByObject);

            TEKCO_AnonymizationChainRunner.startNext(ctx);
            return auditLogId;
        } catch (Exception e) {
            TEKCO_AnonymizationBypassService.restoreQuietly(bypassSnapshot);
            throw e;
        }
    }

    private static List<TEKCO_AnonymizationFieldConfig__mdt> loadScopedConfigs(
        LaunchRequest request
    ) {
        if (request.objectApiNames == null || request.objectApiNames.isEmpty()) {
            return new List<TEKCO_AnonymizationFieldConfig__mdt>();
        }
        return TEKCO_AnonymizationConfigSelector.scopedConfigs(
            request.objectApiNames, request.selectedRecordTypes, null
        );
    }

    private static TEKCO_AnonymizationRunContext buildContext(
        LaunchRequest request,
        Id auditLogId,
        TEKCO_AnonymizationBypassService.BypassSnapshot bypassSnapshot,
        List<TEKCO_AnonymizationFieldConfig__mdt> scopedConfigs,
        Map<String, List<String>> configDevNamesByObject,
        Map<String, List<String>> historyDevNamesByObject,
        Map<String, String> additionalFiltersByObject,
        List<TEKCO_AnonymizationFieldConfig__mdt> filterConfigs
    ) {
        TEKCO_AnonymizationRunContext ctx = new TEKCO_AnonymizationRunContext();
        ctx.auditLogId                    = auditLogId;
        ctx.byId                          = request.byId;
        ctx.bypassSnapshot                = bypassSnapshot;
        ctx.selectedBrands                = request.selectedBrands;
        ctx.selectedRecordTypes           = request.selectedRecordTypes;
        ctx.recordIdsByObject             = request.recordIdsByObject;
        ctx.configDevNamesByObject        = configDevNamesByObject;
        ctx.historyConfigDevNamesByObject = historyDevNamesByObject;
        ctx.additionalFiltersByObject     = additionalFiltersByObject;
        ctx.addErrors(TEKCO_AnonymizationGuard.validatePatternTypes(scopedConfigs));
        ctx.addErrors(TEKCO_AnonymizationGuard.validateAdditionalFilters(filterConfigs));
        return ctx;
    }

    private static void planSteps(
        TEKCO_AnonymizationRunContext ctx,
        List<String> fieldObjects,
        List<TEKCO_AnonymizationFieldConfig__mdt> contentDocConfigs,
        Map<String, List<String>> historyDevNamesByObject
    ) {
        for (String objectApiName : fieldObjects) {
            ctx.addStep(TEKCO_AnonymizationRunContext.PHASE_FIELD, objectApiName);
        }
        for (TEKCO_AnonymizationFieldConfig__mdt contentDocConfig : contentDocConfigs) {
            ctx.addStep(TEKCO_AnonymizationRunContext.PHASE_CD, contentDocConfig.DeveloperName);
        }
        for (String objectApiName : historyDevNamesByObject.keySet()) {
            ctx.addStep(TEKCO_AnonymizationRunContext.PHASE_HISTORY, objectApiName);
        }
    }

    public static String labelFor(List<String> values) {
        return values == null || values.isEmpty() ? 'ALL' : String.join(values, ', ');
    }
}
