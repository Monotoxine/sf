/**
 * @description AuraEnabled controller for the "By Criteria" tab of tekcoDataAnonymizationAdmin LWC.
 */
public with sharing class TEKCO_AnonymizationController {

    private static final String PATTERN_TYPE_DELETE_CONTENT_DOCUMENT  = 'DELETE_CONTENT_DOCUMENT';

    @AuraEnabled(cacheable=false)
    public static List<Map<String, String>> getBrands() {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        TEKCO_AnonymizationOrgConfigService.OrgConfig cfg = TEKCO_AnonymizationOrgConfigService.getConfig();
        List<Map<String, String>> brandOptions = new List<Map<String, String>>{
            new Map<String, String>{
                'label' => TEKCO_AnonymizationOrgConfigService.NO_BRAND,
                'value' => TEKCO_AnonymizationOrgConfigService.NO_BRAND
            }
        };

        if (cfg.usesBrandObject()) {
            // Portugal mode: query the brand lookup object
            if (String.isBlank(cfg.brandObjectApiName) || String.isBlank(cfg.brandCodeField)) {
                throw new AuraHandledException(
                    'Org config error: TEKCO_BrandObjectApiName__c and TEKCO_BrandCodeField__c must be set when using a brand object.'
                );
            }
            String labelField = String.isNotBlank(cfg.brandCountryField)
                ? cfg.brandCodeField + ', ' + cfg.brandCountryField
                : cfg.brandCodeField;
            String soql = 'SELECT ' + labelField + ' FROM ' + cfg.brandObjectApiName + ' ORDER BY ' + cfg.brandCodeField;
            try {
                for (SObject rec : Database.query(soql)) {
                    String code    = String.valueOf(rec.get(cfg.brandCodeField));
                    String country = String.isNotBlank(cfg.brandCountryField)
                        ? String.valueOf(rec.get(cfg.brandCountryField)) : null;
                    String label   = String.isNotBlank(country) ? code + ' (' + country + ')' : code;
                    brandOptions.add(new Map<String, String>{ 'label' => label, 'value' => code });
                }
            } catch (Exception e) {
                throw new AuraHandledException(
                    'Could not load brands from ' + cfg.brandObjectApiName + '. Error: ' + e.getMessage()
                );
            }
        } else {
            // Default mode: TEKCO_Brand__c picklist on Account
            try {
                Schema.DescribeFieldResult fieldDescriptor =
                    Schema.SObjectType.Account.fields.getMap()
                        .get('tekco_brand__c')
                        .getDescribe();
                for (Schema.PicklistEntry entry : fieldDescriptor.getPicklistValues()) {
                    if (entry.isActive()) {
                        brandOptions.add(new Map<String, String>{
                            'label' => entry.getLabel() == entry.getValue()
                                ? entry.getLabel()
                                : entry.getLabel() + ' (' + entry.getValue() + ')',
                            'value' => entry.getValue()
                        });
                    }
                }
            } catch (Exception e) {
                throw new AuraHandledException(
                    'Could not load TEKCO_Brands picklist values. Verify that Account.TEKCO_Brand__c uses the TEKCO_Brands global value set. Error: '
                    + e.getMessage()
                );
            }
        }
        return brandOptions;
    }

    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getObjects() {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        Set<String> objectNames = new Set<String>();
        for (TEKCO_AnonymizationFieldConfig__mdt fc : [
            SELECT TEKCO_ObjectApiName__c
            FROM TEKCO_AnonymizationFieldConfig__mdt
            WHERE TEKCO_IsActive__c = true
              AND TEKCO_ObjectApiName__c != null
        ]) {
            objectNames.add(fc.TEKCO_ObjectApiName__c);
        }

        List<String> sortedObjects = new List<String>(objectNames);
        sortedObjects.sort();

        List<Map<String, String>> options = new List<Map<String, String>>();
        for (String obj : sortedObjects) {
            options.add(new Map<String, String>{ 'label' => obj, 'value' => obj });
        }
        return options;
    }

    private static List<String> getObjectApiNames() {
        List<String> result = new List<String>();
        for (Map<String, String> opt : getObjects()) {
            result.add(opt.get('value'));
        }
        return result;
    }

    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getRecordTypes(List<String> selectedObjects) {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        if (selectedObjects == null || selectedObjects.isEmpty()) return new List<Map<String, String>>();
        Map<String, String> lowerToOriginal = new Map<String, String>();
        Map<String, Set<String>> rtsByObject = new Map<String, Set<String>>();
        for (String obj : selectedObjects) {
            String lower = obj.toLowerCase();
            lowerToOriginal.put(lower, obj);
            rtsByObject.put(lower, new Set<String>());
        }

        for (TEKCO_AnonymizationFieldConfig__mdt cfg : [
            SELECT TEKCO_RecordTypeDeveloperName__c, TEKCO_ObjectApiName__c
            FROM TEKCO_AnonymizationFieldConfig__mdt
            WHERE TEKCO_IsActive__c = true
              AND TEKCO_ObjectApiName__c IN :selectedObjects
              AND TEKCO_RecordTypeDeveloperName__c != null
        ]) {
            Set<String> rts = rtsByObject.get(cfg.TEKCO_ObjectApiName__c.toLowerCase());
            if (rts != null) rts.addAll(TEKCO_AnonymizationConfigSelector.recordTypesOf(cfg));
        }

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
        List<TEKCO_AnonymizationFieldConfig__mdt> fieldConfigRecords;
        if (selectedObjects == null || selectedObjects.isEmpty()) {
            fieldConfigRecords = [
                SELECT
                    DeveloperName,
                    MasterLabel,
                    TEKCO_ObjectApiName__c,
                    TEKCO_FieldApiName__c,
                    TEKCO_PatternType__c,
                    TEKCO_IsActive__c,
                    TEKCO_RecordTypeDeveloperName__c,
                    TEKCO_DeleteHistory__c,
                    TEKCO_ParentObjectApiName__c,
                    TEKCO_ParentLookupFieldApiName__c,
                    TEKCO_AdditionalFilter__c
                FROM TEKCO_AnonymizationFieldConfig__mdt
                WHERE TEKCO_IsActive__c = true
                ORDER BY TEKCO_ObjectApiName__c, TEKCO_FieldApiName__c
            ];
        } else {
            fieldConfigRecords = [
                SELECT
                    DeveloperName,
                    MasterLabel,
                    TEKCO_ObjectApiName__c,
                    TEKCO_FieldApiName__c,
                    TEKCO_PatternType__c,
                    TEKCO_IsActive__c,
                    TEKCO_RecordTypeDeveloperName__c,
                    TEKCO_DeleteHistory__c,
                    TEKCO_ParentObjectApiName__c,
                    TEKCO_ParentLookupFieldApiName__c,
                    TEKCO_AdditionalFilter__c
                FROM TEKCO_AnonymizationFieldConfig__mdt
                WHERE TEKCO_IsActive__c = true
                  AND TEKCO_ObjectApiName__c IN :selectedObjects
                ORDER BY TEKCO_ObjectApiName__c, TEKCO_FieldApiName__c
            ];
        }

        Map<String, TEKCO_AnonymizationPattern__mdt> patternsByType = buildPatternMap();
        List<FieldConfigDTO> fieldConfigDtos = new List<FieldConfigDTO>();

        for (TEKCO_AnonymizationFieldConfig__mdt fieldConfig : fieldConfigRecords) {
            FieldConfigDTO fieldConfigDto                 = new FieldConfigDTO();
            fieldConfigDto.developerName                  = fieldConfig.DeveloperName;
            fieldConfigDto.label                          = fieldConfig.MasterLabel;
            fieldConfigDto.objectApiName                  = fieldConfig.TEKCO_ObjectApiName__c;
            fieldConfigDto.fieldApiName                   = fieldConfig.TEKCO_FieldApiName__c;
            fieldConfigDto.patternType                    = fieldConfig.TEKCO_PatternType__c;
            fieldConfigDto.recordTypeDeveloperName        = fieldConfig.TEKCO_RecordTypeDeveloperName__c;
            fieldConfigDto.deleteHistory                  = fieldConfig.TEKCO_DeleteHistory__c;
            fieldConfigDto.parentObjectApiName            = fieldConfig.TEKCO_ParentObjectApiName__c;
            fieldConfigDto.parentLookupFieldApiName       = fieldConfig.TEKCO_ParentLookupFieldApiName__c;
            fieldConfigDto.additionalFilter               = fieldConfig.TEKCO_AdditionalFilter__c;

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
    public static List<PreviewCountDTO> getPreviewCounts(
        List<String> selectedBrands,
        List<String> selectedObjects,
        List<String> selectedRecordTypes
    ) {
        TEKCO_AnonymizationGuard.assertCanAnonymize();

        List<String> objectsToCount = new List<String>();
        if (selectedObjects != null && !selectedObjects.isEmpty()) {
            for (String obj : selectedObjects) {
                objectsToCount.add(TEKCO_AnonymizationGuard.requireConfiguredObject(obj));
            }
        } else {
            objectsToCount = getObjectApiNames();
        }

        List<TEKCO_AnonymizationFieldConfig__mdt> allConfigs = [
            SELECT TEKCO_ObjectApiName__c, TEKCO_PatternType__c, TEKCO_RecordTypeDeveloperName__c,
                   TEKCO_AdditionalFilter__c
            FROM TEKCO_AnonymizationFieldConfig__mdt
            WHERE TEKCO_IsActive__c = true
              AND TEKCO_ObjectApiName__c IN :objectsToCount
        ];

        Map<String, Integer> totalByObject      = new Map<String, Integer>();
        Map<String, Integer> contentDocByObject = new Map<String, Integer>();
        Map<String, List<TEKCO_AnonymizationFieldConfig__mdt>> configsByObject =
            new Map<String, List<TEKCO_AnonymizationFieldConfig__mdt>>();

        for (TEKCO_AnonymizationFieldConfig__mdt fc
                : TEKCO_AnonymizationConfigSelector.filterByRecordTypes(allConfigs, selectedRecordTypes)) {
            String obj = fc.TEKCO_ObjectApiName__c;
            totalByObject.put(obj, (totalByObject.get(obj) != null ? totalByObject.get(obj) : 0) + 1);
            if (fc.TEKCO_PatternType__c == PATTERN_TYPE_DELETE_CONTENT_DOCUMENT) {
                contentDocByObject.put(obj, (contentDocByObject.get(obj) != null ? contentDocByObject.get(obj) : 0) + 1);
            }
            if (!configsByObject.containsKey(obj)) {
                configsByObject.put(obj, new List<TEKCO_AnonymizationFieldConfig__mdt>());
            }
            configsByObject.get(obj).add(fc);
        }

        Integer queriesRemaining = Limits.getLimitQueries() - Limits.getQueries();
        if (objectsToCount.size() > queriesRemaining) {
            throw new AuraHandledException(
                'Preview requires ' + objectsToCount.size() + ' queries but only '
                + queriesRemaining + ' remain in this transaction. Select fewer objects.'
            );
        }

        Boolean hasBrandSelection = selectedBrands != null && !selectedBrands.isEmpty();

        List<PreviewCountDTO> results = new List<PreviewCountDTO>();
        for (String objectApiName : objectsToCount) {
            PreviewCountDTO dto    = new PreviewCountDTO();
            dto.objectApiName      = objectApiName;
            Integer total          = totalByObject.get(objectApiName) != null ? totalByObject.get(objectApiName) : 0;
            Integer contentDoc     = contentDocByObject.get(objectApiName) != null ? contentDocByObject.get(objectApiName) : 0;
            dto.isContentDocOnly   = total > 0 && total == contentDoc;

            if (!configsByObject.containsKey(objectApiName)) {
                dto.count = 0;
                results.add(dto);
                continue;
            }

            try {
                List<String> conditions = new List<String>();
                String brandCondition = TEKCO_AnonymizationScopeQueryBuilder.brandCondition(
                    objectApiName, selectedBrands,
                    TEKCO_AnonymizationScopeQueryBuilder.emailMessagePatternOf(configsByObject.get(objectApiName)) != null
                );
                if (brandCondition != null) {
                    conditions.add(brandCondition);
                }
                if (hasBrandSelection) {
                    dto.brandFilterApplied = brandCondition != null;
                }
                conditions.add(TEKCO_AnonymizationScopeQueryBuilder.recordTypeCondition(
                    objectApiName, selectedRecordTypes, configsByObject.get(objectApiName)
                ));
                conditions.add(TEKCO_AnonymizationScopeQueryBuilder.combineAdditionalFilters(
                    configsByObject.get(objectApiName)
                ));
                String whereClause = TEKCO_AnonymizationScopeQueryBuilder.whereClause(conditions);
                dto.count = Database.countQuery('SELECT COUNT() FROM ' + objectApiName + whereClause);
            } catch (Exception e) {
                dto.count = -1;
            }
            results.add(dto);
        }
        return results;
    }

    @AuraEnabled
    public static Integer recoverAbandonedRuns() {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        return TEKCO_AnonymizationGuard.recoverAbandonedRuns();
    }

    @AuraEnabled(cacheable=false)
    public static List<TEKCO_AnonymizationAuditLog__c> getAuditLogs() {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        return [
            SELECT
                Name,
                TEKCO_ObjectApiName__c,
                TEKCO_BrandFilter__c,
                TEKCO_Status__c,
                TEKCO_RecordsProcessed__c,
                TEKCO_RecordsFailed__c,
                TEKCO_DocumentsDeleted__c,
                TEKCO_HistoryRecordsDeleted__c,
                TEKCO_StartTime__c,
                TEKCO_EndTime__c,
                TEKCO_JobId__c,
                TEKCO_RunMode__c,
                TEKCO_TriggeredBy__r.Name,
                TEKCO_ErrorMessage__c
            FROM TEKCO_AnonymizationAuditLog__c
            WHERE (TEKCO_RunMode__c = 'BY_CRITERIA'
                   OR (TEKCO_RunMode__c = null AND (NOT TEKCO_BrandFilter__c LIKE 'BY_ID%')))
            ORDER BY TEKCO_StartTime__c DESC
            LIMIT 20
        ];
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
        TEKCO_AnonymizationOrgConfigService.assertIsSandbox();

        if (selectedObjects == null || selectedObjects.isEmpty()) {
            selectedObjects = getObjectApiNames();
        } else {
            List<String> validated = new List<String>();
            for (String obj : selectedObjects) {
                validated.add(TEKCO_AnonymizationGuard.requireConfiguredObject(obj));
            }
            selectedObjects = validated;
        }
        if (selectedObjects.isEmpty()) {
            throw TEKCO_AnonymizationGuard.rejection(
                'No active field configurations found. Check TEKCO_AnonymizationFieldConfig__mdt records.'
            );
        }

        TEKCO_AnonymizationLaunchService.LaunchRequest request =
            new TEKCO_AnonymizationLaunchService.LaunchRequest();
        request.byId                = false;
        request.objectApiNames      = selectedObjects;
        request.selectedBrands      = selectedBrands != null ? selectedBrands : new List<String>();
        request.selectedRecordTypes = selectedRecordTypes;
        if (excludedFields        != null) request.excludedFieldKeys.addAll(excludedFields);
        if (disabledHistoryFields != null) request.disabledHistoryFieldKeys.addAll(disabledHistoryFields);
        request.brandFilterLabel    = (selectedBrands == null || selectedBrands.isEmpty())
            ? 'ALL'
            : String.join(selectedBrands, ', ');
        request.objectsLabel        = String.join(selectedObjects, ', ');
        request.nothingToDoMessage  = 'No active field configurations found for selected scope.';

        return TEKCO_AnonymizationLaunchService.launch(request);
    }

    @AuraEnabled(cacheable=false)
    public static List<String> getConfigHealth() {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        try {
            return TEKCO_AnonymizationGuard.validateConfiguration();
        } catch (Exception e) {
            throw new AuraHandledException('Configuration check failed: ' + e.getMessage());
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
            throw new AuraHandledException('Preview failed: ' + e.getMessage());
        }
    }

    private static Map<String, TEKCO_AnonymizationPattern__mdt> buildPatternMap() {
        return TEKCO_AnonymizationConfigSelector.buildPatternMap();
    }

      public class PreviewCountDTO {
        @AuraEnabled public String  objectApiName;
        @AuraEnabled public Integer count;
        @AuraEnabled public Boolean isContentDocOnly;
        @AuraEnabled public Boolean brandFilterApplied;
    }
    
        public class FieldConfigDTO {
        @AuraEnabled public String  developerName;
        @AuraEnabled public String  label;
        @AuraEnabled public String  objectApiName;
        @AuraEnabled public String  fieldApiName;
        @AuraEnabled public String  patternType;
        @AuraEnabled public String  patternDescription;
        @AuraEnabled public String  recordTypeDeveloperName;
        @AuraEnabled public Boolean deleteHistory;
        @AuraEnabled public String  parentObjectApiName;
        @AuraEnabled public String  parentLookupFieldApiName;
        @AuraEnabled public String  additionalFilter;
    }
}