/**
 * @description AuraEnabled controller for the "By ID" tab of tekcoDataAnonymizationAdmin LWC.
 */
public with sharing class TEKCO_AnonymizationByIdController {

    @AuraEnabled(cacheable=false)
    public static ResolveResultDTO resolveIds(
        List<String> rawIds,
        String resolveMode,
        String targetObject,
        String externalIdField
    ) {
        TEKCO_AnonymizationGuard.assertCanAnonymize();

        ResolveResultDTO result = new ResolveResultDTO();
        result.directObjects = new List<ObjectScopeDTO>();
        result.childObjects  = new List<ObjectScopeDTO>();
        result.invalidIds    = new List<String>();
        result.brands        = new List<String>();
        result.totalValid    = 0;

        if (rawIds == null || rawIds.isEmpty()) return result;

        TEKCO_AnonymizationByIdScopeService.Scope scope =
            TEKCO_AnonymizationByIdScopeService.resolve(rawIds, resolveMode, targetObject, externalIdField);
        result.invalidIds = scope.invalidIds;

        for (String obj : scope.directIdsByObject.keySet()) {
            result.directObjects.add(objectScope(obj, scope.directIdsByObject.get(obj).size(), 'direct'));
        }
        for (String childObj : scope.childIdsByObject.keySet()) {
            TEKCO_AnonymizationByIdScopeService.ChildRelation rel = scope.childRelations.get(childObj);
            result.childObjects.add(objectScope(
                childObj, scope.childIdsByObject.get(childObj).size(),
                'via ' + rel.parentObjectApiName + '.' + rel.parentLookupField
            ));
        }
        result.totalValid = scope.totalRecords();
        result.brands = TEKCO_AnonymizationByIdScopeService.brandsOf(scope.directIdsByObject);
        return result;
    }

    @AuraEnabled
    public static Id startAnonymizationByIds(
        List<String> rawIds,
        String resolveMode,
        String targetObject,
        String externalIdField,
        List<String> excludedFields,
        List<String> noHistoryFields
    ) {
        TEKCO_AnonymizationGuard.assertCanAnonymize();

        if (rawIds == null || rawIds.isEmpty()) {
            throw TEKCO_AnonymizationGuard.rejection('No IDs provided.');
        }

        TEKCO_AnonymizationByIdScopeService.Scope scope =
            TEKCO_AnonymizationByIdScopeService.resolve(rawIds, resolveMode, targetObject, externalIdField);
        if (scope.parsedIdsByObject.isEmpty()) {
            throw TEKCO_AnonymizationGuard.rejection('No valid Salesforce IDs found.'
                + (scope.invalidIds.isEmpty() ? '' : ' Invalid: ' + String.join(scope.invalidIds, ', ')));
        }

        return TEKCO_AnonymizationLaunchService.launchByIds(scope, excludedFields, noHistoryFields);
    }

    @AuraEnabled(cacheable=false)
    public static List<TEKCO_AnonymizationAuditLog__c> getAuditLogsByid() {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        return TEKCO_AnonymizationAuditService.recentLogs(TEKCO_AnonymizationAuditService.RUN_MODE_BY_ID);
    }

    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getDirectObjects() {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        return TEKCO_AnonymizationController.toOptions(TEKCO_AnonymizationConfigSelector.parentlessObjects());
    }

    @AuraEnabled(cacheable=true)
    public static List<String> getExternalIdFieldsForObject(String objectApiName) {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        return TEKCO_AnonymizationByIdScopeService.externalIdFields(objectApiName);
    }

    @AuraEnabled(cacheable=false)
    public static TEKCO_AnonymizationPreviewService.PreviewSampleDTO previewSampleByIds(
        List<String> rawIds,
        String resolveMode,
        String targetObject,
        String externalIdField,
        String objectApiName,
        List<String> excludedFields,
        Integer sampleSize
    ) {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        if (rawIds == null || rawIds.isEmpty() || String.isBlank(objectApiName)) {
            throw TEKCO_AnonymizationGuard.rejection('Provide at least one ID and an object to preview.');
        }
        try {
            return TEKCO_AnonymizationPreviewService.previewByIds(
                objectApiName,
                TEKCO_AnonymizationByIdScopeService.idsForPreview(
                    rawIds, resolveMode, targetObject, externalIdField, objectApiName
                ),
                excludedFields,
                sampleSize
            );
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw TEKCO_AnonymizationGuard.rejection('Preview failed: ' + e.getMessage());
        }
    }

    private static ObjectScopeDTO objectScope(String objectApiName, Integer recordCount, String sourceLabel) {
        ObjectScopeDTO dto = new ObjectScopeDTO();
        dto.objectApiName  = objectApiName;
        dto.recordCount    = recordCount;
        dto.sourceLabel    = sourceLabel;
        return dto;
    }

    public class ResolveResultDTO {
        @AuraEnabled public List<ObjectScopeDTO> directObjects;
        @AuraEnabled public List<ObjectScopeDTO> childObjects;
        @AuraEnabled public List<String>         invalidIds;
        @AuraEnabled public List<String>         brands;
        @AuraEnabled public Integer              totalValid;
    }

    public class ObjectScopeDTO {
        @AuraEnabled public String  objectApiName;
        @AuraEnabled public Integer recordCount;
        @AuraEnabled public String  sourceLabel;
    }
}
