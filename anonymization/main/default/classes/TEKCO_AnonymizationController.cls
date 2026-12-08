/**
 * @description AuraEnabled controller for the "By Criteria" tab of tekcoDataAnonymizationAdmin LWC.
 */
public with sharing class TEKCO_AnonymizationController {

    @AuraEnabled(cacheable=false)
    public static List<Map<String, String>> getBrands() {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        return TEKCO_AnonymizationOrgConfigService.brandOptions();
    }

    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getObjects() {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        return toOptions(TEKCO_AnonymizationConfigSelector.configuredObjects());
    }

    public static List<Map<String, String>> toOptions(List<String> values) {
        List<Map<String, String>> options = new List<Map<String, String>>();
        for (String value : values) {
            options.add(new Map<String, String>{ 'label' => value, 'value' => value });
        }
        return options;
    }

    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getRecordTypes(List<String> selectedObjects) {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        if (selectedObjects == null || selectedObjects.isEmpty()) return new List<Map<String, String>>();
        Map<String, Set<String>> rtsByObject = TEKCO_AnonymizationConfigSelector.recordTypesByObject(selectedObjects);

        List<Map<String, String>> options = new List<Map<String, String>>();
        for (String obj : selectedObjects) {
            List<String> sortedRts = new List<String>(rtsByObject.get(obj.toLowerCase()));
            sortedRts.sort();
            for (String rt : sortedRts) {
                options.add(new Map<String, String>{
                    'label' => rt + ' (' + obj + ')',
                    'value' => rt
                });
            }
        }
        return options;
    }

    @AuraEnabled(cacheable=true)
    public static List<FieldConfigDTO> getFieldConfigs(List<String> selectedObjects) {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        List<String> objectApiNames = (selectedObjects == null || selectedObjects.isEmpty())
            ? TEKCO_AnonymizationConfigSelector.configuredObjects()
            : selectedObjects;

        Map<String, TEKCO_AnonymizationPattern__mdt> patternsByType =
            TEKCO_AnonymizationConfigSelector.buildPatternMap();
        List<FieldConfigDTO> fieldConfigDtos = new List<FieldConfigDTO>();

        for (TEKCO_AnonymizationFieldConfig__mdt fieldConfig : TEKCO_AnonymizationConfigSelector.activeConfigs(objectApiNames)) {
            FieldConfigDTO fieldConfigDto          = new FieldConfigDTO();
            fieldConfigDto.configKey               = TEKCO_AnonymizationConfigSelector.configKey(fieldConfig);
            fieldConfigDto.label                   = fieldConfig.MasterLabel;
            fieldConfigDto.objectApiName           = fieldConfig.TEKCO_ObjectApiName__c;
            fieldConfigDto.fieldApiName            = fieldConfig.TEKCO_FieldApiName__c;
            fieldConfigDto.patternType             = fieldConfig.TEKCO_PatternType__c;
            fieldConfigDto.isContentDoc            =
                TEKCO_AnonymizationPatternService.isContentDocPattern(fieldConfig.TEKCO_PatternType__c);
            fieldConfigDto.recordTypes             = new List<String>(TEKCO_AnonymizationConfigSelector.recordTypesOf(fieldConfig));
            fieldConfigDto.recordTypes.sort();
            fieldConfigDto.deleteHistory           = fieldConfig.TEKCO_DeleteHistory__c;
            fieldConfigDto.additionalFilter        = fieldConfig.TEKCO_AdditionalFilter__c;

            TEKCO_AnonymizationPattern__mdt patternRecord = patternsByType.get(fieldConfig.TEKCO_PatternType__c);
            fieldConfigDto.patternDescription = (patternRecord != null
                    && String.isNotBlank(patternRecord.TEKCO_Description__c))
                ? patternRecord.TEKCO_Description__c
                : fieldConfig.TEKCO_PatternType__c;

            fieldConfigDtos.add(fieldConfigDto);
        }
        return fieldConfigDtos;
    }

    @AuraEnabled(cacheable=false)
    public static List<TEKCO_AnonymizationPreviewService.PreviewCountDTO> getPreviewCounts(
        List<String> selectedBrands,
        List<String> selectedObjects,
        List<String> selectedRecordTypes,
        List<String> excludedFields
    ) {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        return TEKCO_AnonymizationPreviewService.countScope(
            selectedBrands,
            TEKCO_AnonymizationGuard.requireConfiguredObjects(selectedObjects),
            selectedRecordTypes,
            excludedFields
        );
    }

    @AuraEnabled
    public static Integer recoverAbandonedRuns() {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        return TEKCO_AnonymizationChainRunner.recoverAbandonedRuns();
    }

    @AuraEnabled(cacheable=false)
    public static List<TEKCO_AnonymizationAuditLog__c> getAuditLogs() {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        return TEKCO_AnonymizationAuditService.recentLogs(TEKCO_AnonymizationAuditService.RUN_MODE_BY_CRITERIA);
    }

    @AuraEnabled
    public static Id startAnonymization(
        List<String> selectedBrands,
        List<String> selectedObjects,
        List<String> excludedFields,
        List<String> selectedRecordTypes,
        List<String> disabledHistoryFields
    ) {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        return TEKCO_AnonymizationLaunchService.launchByCriteria(
            selectedBrands, selectedObjects, excludedFields, selectedRecordTypes, disabledHistoryFields
        );
    }

    @AuraEnabled(cacheable=false)
    public static List<String> getConfigHealth() {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        try {
            return TEKCO_AnonymizationGuard.validateConfiguration();
        } catch (Exception e) {
            throw TEKCO_AnonymizationGuard.rejection('Configuration check failed: ' + e.getMessage());
        }
    }

    @AuraEnabled(cacheable=false)
    public static TEKCO_AnonymizationPreviewService.PreviewSampleDTO previewSample(
        String objectApiName,
        List<String> selectedBrands,
        List<String> selectedRecordTypes,
        List<String> excludedFields,
        Integer sampleSize
    ) {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        try {
            return TEKCO_AnonymizationPreviewService.previewByCriteria(
                objectApiName, selectedBrands, selectedRecordTypes, excludedFields, sampleSize
            );
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw TEKCO_AnonymizationGuard.rejection('Preview failed: ' + e.getMessage());
        }
    }

    public class FieldConfigDTO {
        @AuraEnabled public String       configKey;
        @AuraEnabled public String       label;
        @AuraEnabled public String       objectApiName;
        @AuraEnabled public String       fieldApiName;
        @AuraEnabled public String       patternType;
        @AuraEnabled public Boolean      isContentDoc;
        @AuraEnabled public String       patternDescription;
        @AuraEnabled public List<String> recordTypes;
        @AuraEnabled public Boolean      deleteHistory;
        @AuraEnabled public String       additionalFilter;
    }
}
