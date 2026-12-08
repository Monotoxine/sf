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

    public class PreviewCountDTO {
        @AuraEnabled public String  objectApiName;
        @AuraEnabled public Integer count;
        @AuraEnabled public Boolean isContentDocOnly;
        @AuraEnabled public String  brandFilter;
    }

    public static List<PreviewCountDTO> countScope(
        List<String> selectedBrands,
        List<String> objectApiNames,
        List<String> selectedRecordTypes,
        List<String> excludedFields
    ) {
        Map<String, List<TEKCO_AnonymizationFieldConfig__mdt>> configsByObject =
            TEKCO_AnonymizationConfigSelector.byObject(
                TEKCO_AnonymizationConfigSelector.scopedConfigs(objectApiNames, selectedRecordTypes, asSet(excludedFields))
            );
        TEKCO_AnonymizationGuard.assertQueryBudget(objectApiNames.size());

        Boolean hasBrandSelection = selectedBrands != null && !selectedBrands.isEmpty();
        List<PreviewCountDTO> results = new List<PreviewCountDTO>();
        for (String objectApiName : objectApiNames) {
            PreviewCountDTO dto = new PreviewCountDTO();
            dto.objectApiName   = objectApiName;
            dto.isContentDocOnly = false;
            List<TEKCO_AnonymizationFieldConfig__mdt> configs = configsByObject.get(objectApiName);
            if (configs == null) {
                dto.count = 0;
                results.add(dto);
                continue;
            }

            Integer contentDoc = 0;
            for (TEKCO_AnonymizationFieldConfig__mdt fc : configs) {
                if (TEKCO_AnonymizationPatternService.isContentDocPattern(fc.TEKCO_PatternType__c)) contentDoc++;
            }
            dto.isContentDocOnly = contentDoc == configs.size();

            try {
                if (hasBrandSelection) {
                    dto.brandFilter = TEKCO_AnonymizationScopeQueryBuilder.brandFilter(
                        objectApiName, selectedBrands, configs
                    ).kind;
                }
                dto.count = Database.countQuery(TEKCO_AnonymizationScopeQueryBuilder.buildCountQuery(
                    objectApiName, selectedBrands, selectedRecordTypes, configs
                ));
            } catch (Exception e) {
                dto.count = -1;
            }
            results.add(dto);
        }
        return results;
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
            scopedConfigs(safeObject, selectedRecordTypes, excludedFields);

        List<String> conditions = TEKCO_AnonymizationScopeQueryBuilder.criteriaConditions(
            safeObject, selectedBrands, selectedRecordTypes, configs,
            TEKCO_AnonymizationScopeQueryBuilder.combineAdditionalFilters(configs)
        );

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
            scopedConfigs(safeObject, null, excludedFields);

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
        String soql = TEKCO_AnonymizationScopeQueryBuilder.buildSampleQuery(
            objectApiName, selection.fields, conditions, limitSize
        );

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
            ? TEKCO_AnonymizationOrgConfigService.recordTypeDevNamesById(objectApiName)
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
                    record.Id, TEKCO_AnonymizationConfigSelector.emailMessagePatternOf(selection.validConfigs)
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

    private static List<TEKCO_AnonymizationFieldConfig__mdt> scopedConfigs(
        String objectApiName, List<String> selectedRecordTypes, List<String> excludedFields
    ) {
        return TEKCO_AnonymizationConfigSelector.scopedConfigs(
            new List<String>{ objectApiName }, selectedRecordTypes, asSet(excludedFields)
        );
    }

    private static Set<String> asSet(List<String> values) {
        return values == null ? new Set<String>() : new Set<String>(values);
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
