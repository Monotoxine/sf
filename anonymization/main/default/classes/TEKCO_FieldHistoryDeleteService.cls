/**
 * @description Phase 3 delete logic, called from TEKCO_FieldHistoryBatch.
 */
public inherited sharing class TEKCO_FieldHistoryDeleteService {

    /** Keeps the history rows whose field is anonymized on their parent's record type. */
    public static List<SObject> rowsCoveredByConfigs(
        List<SObject> rows,
        String objectApiName,
        String parentIdFieldName,
        List<TEKCO_AnonymizationFieldConfig__mdt> configs
    ) {
        Map<String, List<TEKCO_AnonymizationFieldConfig__mdt>> configsByField =
            new Map<String, List<TEKCO_AnonymizationFieldConfig__mdt>>();
        Boolean needsRecordTypes = false;
        for (TEKCO_AnonymizationFieldConfig__mdt config : configs) {
            if (String.isBlank(config.TEKCO_FieldApiName__c)) continue;
            String field = config.TEKCO_FieldApiName__c.toLowerCase();
            if (!configsByField.containsKey(field)) {
                configsByField.put(field, new List<TEKCO_AnonymizationFieldConfig__mdt>());
            }
            configsByField.get(field).add(config);
            if (TEKCO_AnonymizationConfigSelector.isRecordTypeScoped(config)) needsRecordTypes = true;
        }

        Map<Id, String> recordTypeByParentId = needsRecordTypes
            ? parentRecordTypes(rows, objectApiName, parentIdFieldName)
            : new Map<Id, String>();

        List<SObject> kept = new List<SObject>();
        for (SObject row : rows) {
            String field = String.valueOf(row.get('Field'));
            List<TEKCO_AnonymizationFieldConfig__mdt> rules = field == null ? null : configsByField.get(field.toLowerCase());
            if (rules == null) continue;
            String parentRecordType = recordTypeByParentId.get((Id) row.get(parentIdFieldName));
            for (TEKCO_AnonymizationFieldConfig__mdt rule : rules) {
                if (TEKCO_AnonymizationConfigSelector.appliesToRecordType(rule, parentRecordType)) {
                    kept.add(row);
                    break;
                }
            }
        }
        return kept;
    }

    private static Map<Id, String> parentRecordTypes(
        List<SObject> rows, String objectApiName, String parentIdFieldName
    ) {
        Map<Id, String> recordTypeByParentId = new Map<Id, String>();
        if (!TEKCO_AnonymizationOrgConfigService.hasRecordTypes(objectApiName)) {
            return recordTypeByParentId;
        }
        Set<Id> parentIds = new Set<Id>();
        for (SObject row : rows) {
            Id parentId = (Id) row.get(parentIdFieldName);
            if (parentId != null) parentIds.add(parentId);
        }
        if (parentIds.isEmpty()) return recordTypeByParentId;
        Map<Id, String> devNameById = TEKCO_AnonymizationOrgConfigService.recordTypeDevNamesById(objectApiName);
        for (SObject parent : Database.queryWithBinds(
            TEKCO_AnonymizationScopeQueryBuilder.buildByIdScopeQuery(
                objectApiName, new Set<String>{ 'Id', 'RecordTypeId' }, 'parentIds'
            ),
            new Map<String, Object>{ 'parentIds' => parentIds },
            AccessLevel.SYSTEM_MODE
        )) {
            String devName = devNameById.get((Id) parent.get('RecordTypeId'));
            if (devName != null) recordTypeByParentId.put(parent.Id, devName);
        }
        return recordTypeByParentId;
    }

    public static TEKCO_AnonymizationRunContext.DeleteOutcome deleteHistoryRecords(List<SObject> scope) {
        TEKCO_AnonymizationRunContext.DeleteOutcome outcome = new TEKCO_AnonymizationRunContext.DeleteOutcome();
        if (scope == null || scope.isEmpty()) return outcome;

        for (Database.DeleteResult deleteResult : Database.delete(scope, false)) {
            if (deleteResult.isSuccess()) {
                outcome.recordsDeleted++;
            } else {
                outcome.recordsFailed++;
                TEKCO_AnonymizationRunContext.addCapped(outcome.errors,
                    TEKCO_AnonymizationRunContext.dmlErrorLine(null, deleteResult.getId(), deleteResult.getErrors()));
            }
        }
        return outcome;
    }
}
