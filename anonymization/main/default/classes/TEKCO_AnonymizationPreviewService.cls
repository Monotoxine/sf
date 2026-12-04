public without sharing class TEKCO_AnonymizationPreviewService {

    public static final Integer MAX_SAMPLE_SIZE = 20;
    private static final Integer DEFAULT_SAMPLE_SIZE = 1;
    private static final Integer MAX_VALUE_LENGTH = 120;

    public class PreviewRowDTO {
        @AuraEnabled public String  recordId;
        @AuraEnabled public String  fieldApiName;
        @AuraEnabled public String  patternType;
        @AuraEnabled public String  beforeValue;
        @AuraEnabled public String  afterValue;
    }

    public class PreviewSampleDTO {
        @AuraEnabled public String        objectApiName;
        @AuraEnabled public Integer       recordsSampled    = 0;
        @AuraEnabled public Integer       recordsChanged    = 0;
        @AuraEnabled public Integer       recordsUnchanged  = 0;
        @AuraEnabled public Integer       recordsToDelete   = 0;
        @AuraEnabled public List<PreviewRowDTO> rows        = new List<PreviewRowDTO>();
        @AuraEnabled public List<String>  warnings          = new List<String>();
    }

    public static PreviewSampleDTO previewByCriteria(
        String objectApiName,
        List<String> selectedBrands,
        List<String> selectedRecordTypes,
        List<String> excludedFields,
        Integer sampleSize
    ) {
        String safeObject = TEKCO_AnonymizationGuard.requireConfiguredObject(objectApiName);

        List<TEKCO_AnonymizationFieldConfig__mdt> configs =
            filterConfigs(loadConfigs(safeObject), selectedRecordTypes, excludedFields);

        List<String> conditions = new List<String>();
        conditions.add(TEKCO_AnonymizationScopeQueryBuilder.brandCondition(
            safeObject, selectedBrands, TEKCO_AnonymizationScopeQueryBuilder.emailMessagePatternOf(configs) != null
        ));
        conditions.add(TEKCO_AnonymizationScopeQueryBuilder.recordTypeCondition(
            safeObject, selectedRecordTypes, configs
        ));
        conditions.add(TEKCO_AnonymizationScopeQueryBuilder.combineAdditionalFilters(configs));

        return runPreview(safeObject, configs, conditions, null, sampleSize);
    }

    public static PreviewSampleDTO previewByIds(
        String objectApiName,
        List<Id> recordIds,
        List<String> excludedFields,
        Integer sampleSize
    ) {
        String safeObject = TEKCO_AnonymizationGuard.requireConfiguredObject(objectApiName);

        PreviewSampleDTO empty = new PreviewSampleDTO();
        empty.objectApiName = safeObject;
        if (recordIds == null || recordIds.isEmpty()) {
            empty.warnings.add('No record ID resolved for ' + safeObject + '.');
            return empty;
        }

        Integer limitSize = boundedSize(sampleSize);
        List<Id> sampleIds = new List<Id>();
        for (Id recordId : recordIds) {
            if (sampleIds.size() >= limitSize) break;
            sampleIds.add(recordId);
        }

        List<TEKCO_AnonymizationFieldConfig__mdt> configs =
            filterConfigs(loadConfigs(safeObject), null, excludedFields);

        return runPreview(
            safeObject, configs, new List<String>{ 'Id IN :sampleIds' },
            new Map<String, Object>{ 'sampleIds' => sampleIds }, limitSize
        );
    }

    private static PreviewSampleDTO runPreview(
        String objectApiName,
        List<TEKCO_AnonymizationFieldConfig__mdt> configs,
        List<String> conditions,
        Map<String, Object> binds,
        Integer sampleSize
    ) {
        PreviewSampleDTO result = new PreviewSampleDTO();
        result.objectApiName    = objectApiName;

        Map<String, TEKCO_AnonymizationPattern__mdt> patternsByType =
            TEKCO_AnonymizationConfigSelector.buildPatternMap();

        TEKCO_AnonymizationScopeQueryBuilder.FieldSelection selection =
            TEKCO_AnonymizationScopeQueryBuilder.buildFieldSelection(
                objectApiName, configs, patternsByType
            );
        result.warnings.addAll(selection.errors);

        if (selection.validConfigs.isEmpty()) {
            result.warnings.add(
                'No field-level pattern applies to ' + objectApiName
                + ' with the current selection — nothing to show.'
            );
            return result;
        }

        Integer limitSize = boundedSize(sampleSize);
        String soql = TEKCO_AnonymizationScopeQueryBuilder.selectClause(selection.fields)
            + ' FROM ' + objectApiName
            + TEKCO_AnonymizationScopeQueryBuilder.whereClause(conditions)
            + ' LIMIT ' + limitSize;

        List<SObject> sample;
        try {
            sample = Database.queryWithBinds(
                soql,
                binds == null ? new Map<String, Object>() : binds,
                AccessLevel.SYSTEM_MODE
            );
        } catch (Exception e) {
            result.warnings.add('Query failed: ' + e.getMessage());
            return result;
        }

        if (sample.isEmpty()) {
            result.warnings.add('No record matches the current selection on ' + objectApiName + '.');
            return result;
        }

        Map<Id, String> recordTypeDevNameById = selection.needsRecordTypeId
            ? loadRecordTypeDevNames(objectApiName)
            : new Map<Id, String>();

        for (SObject record : sample) {
            result.recordsSampled++;
            Map<String, String> beforeByField = new Map<String, String>();

            TEKCO_AnonymizationExecuteService.RecordOutcome outcome =
                TEKCO_AnonymizationExecuteService.applyPatternsTo(
                    record, selection.validConfigs, patternsByType,
                    recordTypeDevNameById, beforeByField
                );

            if (outcome.toDelete) {
                result.recordsToDelete++;
                result.rows.add(deletionRow(
                    record.Id, TEKCO_AnonymizationScopeQueryBuilder.emailMessagePatternOf(selection.validConfigs)
                ));
                continue;
            }
            if (!outcome.modified) {
                result.recordsUnchanged++;
                continue;
            }

            result.recordsChanged++;
            for (String fieldApiName : beforeByField.keySet()) {
                PreviewRowDTO row = new PreviewRowDTO();
                row.recordId     = String.valueOf(record.Id);
                row.fieldApiName = fieldApiName;
                row.patternType  = patternTypeFor(selection.validConfigs, fieldApiName);
                row.beforeValue  = truncate(beforeByField.get(fieldApiName));
                row.afterValue   = truncate(readString(record, fieldApiName));
                result.rows.add(row);
            }
        }
        return result;
    }

    private static PreviewRowDTO deletionRow(Id recordId, String patternType) {
        PreviewRowDTO row = new PreviewRowDTO();
        row.recordId     = String.valueOf(recordId);
        row.fieldApiName = '(whole record)';
        row.patternType  = patternType;
        row.beforeValue  = '(record exists)';
        row.afterValue   = '(record deleted)';
        return row;
    }

    private static List<TEKCO_AnonymizationFieldConfig__mdt> loadConfigs(String objectApiName) {
        return [
            SELECT DeveloperName, TEKCO_ObjectApiName__c, TEKCO_FieldApiName__c,
                   TEKCO_PatternType__c, TEKCO_IsActive__c,
                   TEKCO_RecordTypeDeveloperName__c, TEKCO_DeleteHistory__c,
                   TEKCO_AdditionalFilter__c
            FROM TEKCO_AnonymizationFieldConfig__mdt
            WHERE TEKCO_ObjectApiName__c = :objectApiName AND TEKCO_IsActive__c = true
        ];
    }

    private static List<TEKCO_AnonymizationFieldConfig__mdt> filterConfigs(
        List<TEKCO_AnonymizationFieldConfig__mdt> configs,
        List<String> selectedRecordTypes,
        List<String> excludedFields
    ) {
        Set<String> rtFilter = (selectedRecordTypes == null || selectedRecordTypes.isEmpty())
            ? null : new Set<String>(selectedRecordTypes);
        Set<String> excluded = excludedFields == null
            ? new Set<String>() : new Set<String>(excludedFields);

        List<TEKCO_AnonymizationFieldConfig__mdt> kept =
            new List<TEKCO_AnonymizationFieldConfig__mdt>();
        for (TEKCO_AnonymizationFieldConfig__mdt fc : configs) {
            Set<String> covered = TEKCO_AnonymizationConfigSelector.recordTypesOf(fc);
            if (rtFilter != null && !covered.isEmpty()) {
                covered.retainAll(rtFilter);
                if (covered.isEmpty()) continue;
            }
            String fieldKey = TEKCO_AnonymizationConfigSelector.configKey(fc);
            if (excluded.contains(fieldKey)) continue;
            kept.add(fc);
        }
        return kept;
    }

    private static Map<Id, String> loadRecordTypeDevNames(String objectApiName) {
        Map<Id, String> byId = new Map<Id, String>();
        for (RecordType rt : [
            SELECT Id, DeveloperName FROM RecordType WHERE SobjectType = :objectApiName
        ]) {
            byId.put(rt.Id, rt.DeveloperName);
        }
        return byId;
    }

    private static String patternTypeFor(
        List<TEKCO_AnonymizationFieldConfig__mdt> configs, String fieldApiName
    ) {
        for (TEKCO_AnonymizationFieldConfig__mdt fc : configs) {
            if (fieldApiName.equalsIgnoreCase(fc.TEKCO_FieldApiName__c)) return fc.TEKCO_PatternType__c;
        }
        return '';
    }

    private static String readString(SObject record, String fieldApiName) {
        try {
            Object value = record.get(fieldApiName);
            return value == null ? null : String.valueOf(value);
        } catch (Exception e) {
            return null;
        }
    }

    private static String truncate(String value) {
        if (value == null) return '';
        return value.length() > MAX_VALUE_LENGTH
            ? value.substring(0, MAX_VALUE_LENGTH) + '…'
            : value;
    }

    private static Integer boundedSize(Integer requested) {
        if (requested == null || requested <= 0) return DEFAULT_SAMPLE_SIZE;
        return requested > MAX_SAMPLE_SIZE ? MAX_SAMPLE_SIZE : requested;
    }
}
