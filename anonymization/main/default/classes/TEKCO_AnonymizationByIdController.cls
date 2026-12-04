/**
 * @description AuraEnabled controller for the "By ID" tab of tekcoDataAnonymizationAdmin LWC.
 */
public with sharing class TEKCO_AnonymizationByIdController {

    private static final String MODE_EXTERNAL_ID   = 'EXTERNAL_ID';
    private static final Integer MAX_BY_ID_RECORDS = 50000;

    @AuraEnabled(cacheable=false)
    public static ResolveResultDTO resolveIds(
        List<String> rawIds,
        String resolveMode,
        String targetObject,
        String externalIdField
    ) {
        TEKCO_AnonymizationGuard.assertCanAnonymize();

        ResolveResultDTO result = new ResolveResultDTO();
        result.directObjects   = new List<ObjectScopeDTO>();
        result.childObjects    = new List<ObjectScopeDTO>();
        result.invalidIds      = new List<String>();
        result.brands          = new List<String>();
        result.totalValid      = 0;

        if (rawIds == null || rawIds.isEmpty()) return result;

        Map<String, List<Id>> directIdsByObject =
            resolveDirectIds(rawIds, resolveMode, targetObject, externalIdField, result.invalidIds);

        List<TEKCO_AnonymizationFieldConfig__mdt> allConfigs = loadAllActiveConfigs();
        Set<String> configuredObjects = TEKCO_AnonymizationConfigSelector.configuredObjectsByLower().keySet();

        // Validate direct objects against configured ones
        for (String obj : new List<String>(directIdsByObject.keySet())) {
            List<Id> ids = directIdsByObject.get(obj);
            if (configuredObjects.contains(obj.toLowerCase())) {
                ObjectScopeDTO dto  = new ObjectScopeDTO();
                dto.objectApiName   = obj;
                dto.recordCount     = ids.size();
                dto.sourceLabel     = 'direct';
                result.directObjects.add(dto);
                result.totalValid  += ids.size();
            } else {
                for (Id id : ids) result.invalidIds.add(String.valueOf(id) + ' (' + obj + ' — not configured)');
            }
        }

        // child objects
        Map<String, ChildRelationInfo> childRelByObject = buildChildRelationMap(allConfigs);
        Map<String, List<Id>> childIdsByObject = resolveChildren(childRelByObject, directIdsByObject);
        for (String childObj : childIdsByObject.keySet()) {
            ChildRelationInfo rel = childRelByObject.get(childObj);
            List<Id> childIds = childIdsByObject.get(childObj);
            ObjectScopeDTO dto  = new ObjectScopeDTO();
            dto.objectApiName   = childObj;
            dto.recordCount     = childIds.size();
            dto.sourceLabel     = 'via ' + rel.parentObjectApiName + '.' + rel.parentLookupField;
            result.childObjects.add(dto);
            result.totalValid  += childIds.size();
        }

        // collect distinct brands from direct records
        Set<String> brandSet = new Set<String>();
        TEKCO_AnonymizationOrgConfigService.OrgConfig orgCfg = TEKCO_AnonymizationOrgConfigService.getConfig();
        for (String obj : directIdsByObject.keySet()) {
            List<Id> ids = directIdsByObject.get(obj);
            try {
                if (orgCfg.usesBrandObject()
                        && String.isNotBlank(orgCfg.brandLookupFieldOnRecord)
                        && String.isNotBlank(orgCfg.brandCodeField)) {
                    String relName = orgCfg.brandLookupFieldOnRecord;
                    for (SObject r : Database.query(
                        'SELECT ' + relName + '.' + orgCfg.brandCodeField
                        + ' FROM ' + obj + ' WHERE Id IN :ids'
                    )) {
                        SObject rel = (SObject) r.getSObject(relName);
                        if (rel != null) {
                            Object val = rel.get(orgCfg.brandCodeField);
                            if (val != null) brandSet.add(String.valueOf(val));
                        }
                    }
                } else if (!orgCfg.usesBrandObject()
                        && TEKCO_AnonymizationOrgConfigService.hasField(obj, 'tekco_brand__c')) {
                    for (SObject r : Database.query(
                        'SELECT TEKCO_Brand__c FROM ' + obj
                        + ' WHERE Id IN :ids AND TEKCO_Brand__c != null'
                    )) {
                        brandSet.add((String) r.get('TEKCO_Brand__c'));
                    }
                }
            } catch (Exception e) {  }
        }
        List<String> brandList = new List<String>(brandSet);
        brandList.sort();
        result.brands = brandList;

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
        TEKCO_AnonymizationOrgConfigService.assertIsSandbox();

        if (rawIds == null || rawIds.isEmpty()) {
            throw TEKCO_AnonymizationGuard.rejection('No IDs provided.');
        }

        List<String> parseErrors = new List<String>();
        Map<String, List<Id>> directIdsByObject =
            resolveDirectIds(rawIds, resolveMode, targetObject, externalIdField, parseErrors);

        if (directIdsByObject.isEmpty()) {
            throw TEKCO_AnonymizationGuard.rejection('No valid Salesforce IDs found.'
                + (parseErrors.isEmpty() ? '' : ' Invalid: ' + String.join(parseErrors, ', ')));
        }

        Set<String> configuredObjects = TEKCO_AnonymizationConfigSelector.configuredObjectsByLower().keySet();
        Map<String, ChildRelationInfo> childRelByObject = buildChildRelationMap(loadAllActiveConfigs());

        Map<String, List<Id>> allIdsByObject = new Map<String, List<Id>>();

        for (String obj : directIdsByObject.keySet()) {
            if (configuredObjects.contains(obj.toLowerCase())) {
                allIdsByObject.put(obj, directIdsByObject.get(obj));
            }
        }

        Map<String, List<Id>> childIdsByObject = resolveChildren(childRelByObject, directIdsByObject);
        for (String childObj : childIdsByObject.keySet()) {
            if (!allIdsByObject.containsKey(childObj)) allIdsByObject.put(childObj, new List<Id>());
            allIdsByObject.get(childObj).addAll(childIdsByObject.get(childObj));
        }

        if (allIdsByObject.isEmpty()) {
            throw TEKCO_AnonymizationGuard.rejection(
                'No active anonymization configurations found for the provided records.'
            );
        }

        Integer resolvedCount = 0;
        for (List<Id> ids : allIdsByObject.values()) resolvedCount += ids.size();
        if (resolvedCount > MAX_BY_ID_RECORDS) {
            throw TEKCO_AnonymizationGuard.rejection(
                resolvedCount + ' records resolved (parents and children), maximum '
                + MAX_BY_ID_RECORDS + '. Narrow the ID list, or use the By Criteria tab for a '
                + 'scope of this size.'
            );
        }

        List<String> objectsToProcess = new List<String>(allIdsByObject.keySet());

        TEKCO_AnonymizationLaunchService.LaunchRequest request =
            new TEKCO_AnonymizationLaunchService.LaunchRequest();
        request.byId              = true;
        request.objectApiNames    = objectsToProcess;
        request.recordIdsByObject = allIdsByObject;
        if (excludedFields  != null) request.excludedFieldKeys.addAll(excludedFields);
        if (noHistoryFields != null) request.disabledHistoryFieldKeys.addAll(noHistoryFields);
        request.brandFilterLabel  = 'BY_ID (' + resolvedCount + ' record(s))';
        request.objectsLabel      = String.join(objectsToProcess, ', ');
        request.nothingToDoMessage =
            'No active field configurations found for the provided records.';

        return TEKCO_AnonymizationLaunchService.launch(request);
    }

    @AuraEnabled(cacheable=false)
    public static List<TEKCO_AnonymizationAuditLog__c> getAuditLogsByid() {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        return TEKCO_AnonymizationAuditService.recentLogs(TEKCO_AnonymizationAuditService.RUN_MODE_BY_ID);
    }

    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getDirectObjects() {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        Set<String> seen = new Set<String>();
        for (TEKCO_AnonymizationFieldConfig__mdt fc : [
            SELECT TEKCO_ObjectApiName__c
            FROM TEKCO_AnonymizationFieldConfig__mdt
            WHERE TEKCO_IsActive__c = true
              AND TEKCO_ObjectApiName__c != null
              AND (TEKCO_ParentObjectApiName__c = null OR TEKCO_ParentObjectApiName__c = '')
        ]) {
            seen.add(fc.TEKCO_ObjectApiName__c);
        }
        List<String> sorted = new List<String>(seen);
        sorted.sort();
        List<Map<String, String>> options = new List<Map<String, String>>();
        for (String obj : sorted) {
            options.add(new Map<String, String>{ 'label' => obj, 'value' => obj });
        }
        return options;
    }

    @AuraEnabled(cacheable=true)
    public static List<String> getExternalIdFieldsForObject(String objectApiName) {
        TEKCO_AnonymizationGuard.assertCanAnonymize();
        if (String.isBlank(objectApiName)) return new List<String>();

        Set<String> patternTypesForObj = new Set<String>();
        for (TEKCO_AnonymizationFieldConfig__mdt fc : [
            SELECT TEKCO_PatternType__c
            FROM TEKCO_AnonymizationFieldConfig__mdt
            WHERE TEKCO_ObjectApiName__c = :objectApiName
              AND TEKCO_IsActive__c = true
        ]) {
            if (String.isNotBlank(fc.TEKCO_PatternType__c)) patternTypesForObj.add(fc.TEKCO_PatternType__c);
        }

        Set<String> fields = new Set<String>();
        for (TEKCO_AnonymizationPattern__mdt p : [
            SELECT TEKCO_ExternalIdField__c
            FROM TEKCO_AnonymizationPattern__mdt
            WHERE DeveloperName IN :patternTypesForObj
              AND TEKCO_IsActive__c = true
              AND TEKCO_ExternalIdField__c != null
        ]) {
            if (TEKCO_AnonymizationOrgConfigService.hasField(objectApiName, p.TEKCO_ExternalIdField__c.toLowerCase())) {
                fields.add(p.TEKCO_ExternalIdField__c);
            }
        }

        fields.addAll(TEKCO_AnonymizationOrgConfigService.getExternalIdFieldsOn(objectApiName));

        List<String> result = new List<String>(fields);
        result.sort();
        return result;
    }

    private static Map<String, List<Id>> resolveByExternalIds(
        List<String> rawValues,
        String objectApiName,
        String fieldApiName,
        List<String> invalidOut
    ) {
        Map<String, List<Id>> result = new Map<String, List<Id>>();
        String canonicalObject = TEKCO_AnonymizationGuard.requireConfiguredObject(objectApiName);
        TEKCO_AnonymizationGuard.requireFieldOnObject(canonicalObject, fieldApiName);
        Set<String> values = new Set<String>();
        for (String raw : rawValues) {
            if (String.isNotBlank(raw)) values.add(raw.trim());
        }
        try {
            List<SObject> records = Database.query(
                'SELECT Id, ' + fieldApiName + ' FROM ' + canonicalObject
                + ' WHERE ' + fieldApiName + ' IN :values'
            );
            List<Id> ids = new List<Id>();
            Set<String> matched = new Set<String>();
            for (SObject r : records) {
                ids.add(r.Id);
                matched.add(String.valueOf(r.get(fieldApiName)).toLowerCase());
            }
            if (!ids.isEmpty()) result.put(canonicalObject, ids);
            for (String value : values) {
                if (!matched.contains(value.toLowerCase())) {
                    invalidOut.add(value + ' (no ' + canonicalObject + ' with this ' + fieldApiName + ')');
                }
            }
        } catch (Exception e) {
            invalidOut.add(objectApiName + '.' + fieldApiName + ' — ' + e.getMessage());
        }
        return result;
    }

    private static Map<String, List<Id>> resolveDirectIds(
        List<String> rawIds, String resolveMode, String targetObject, String externalIdField,
        List<String> invalidOut
    ) {
        Boolean byExternalId = resolveMode == MODE_EXTERNAL_ID
            && String.isNotBlank(targetObject) && String.isNotBlank(externalIdField);
        return byExternalId
            ? resolveByExternalIds(rawIds, targetObject, externalIdField, invalidOut)
            : parseAndGroupIds(rawIds, invalidOut);
    }

    private static Map<String, List<Id>> parseAndGroupIds(
        List<String> rawIds, List<String> invalidOut
    ) {
        Map<String, List<Id>> result = new Map<String, List<Id>>();
        for (String rawId : rawIds) {
            String trimmed = rawId.trim();
            if (String.isBlank(trimmed)) continue;
            try {
                Id sfId    = (Id) trimmed;
                String obj = sfId.getSObjectType().getDescribe().getName();
                if (!result.containsKey(obj)) result.put(obj, new List<Id>());
                result.get(obj).add(sfId);
            } catch (Exception e) {
                invalidOut.add(trimmed + ' (invalid ID)');
            }
        }
        return result;
    }

    private static List<TEKCO_AnonymizationFieldConfig__mdt> loadAllActiveConfigs() {
        return [
            SELECT TEKCO_ObjectApiName__c, TEKCO_FieldApiName__c, TEKCO_PatternType__c,
                   TEKCO_IsActive__c, TEKCO_RecordTypeDeveloperName__c, TEKCO_DeleteHistory__c,
                   TEKCO_ParentObjectApiName__c, TEKCO_ParentLookupFieldApiName__c,
                   TEKCO_AdditionalFilter__c
            FROM TEKCO_AnonymizationFieldConfig__mdt
            WHERE TEKCO_IsActive__c = true
              AND TEKCO_ObjectApiName__c != null
        ];
    }

    private static Map<String, List<Id>> resolveChildren(
        Map<String, ChildRelationInfo> childRelByObject, Map<String, List<Id>> directIdsByObject
    ) {
        Map<String, List<Id>> childIdsByObject = new Map<String, List<Id>>();
        for (String childObj : childRelByObject.keySet()) {
            ChildRelationInfo rel = childRelByObject.get(childObj);
            List<Id> parentIds = directIdsByObject.get(rel.parentObjectApiName);
            if (parentIds == null || parentIds.isEmpty()) continue;
            List<Id> childIds = resolveChildIds(childObj, rel, parentIds, null);
            if (!childIds.isEmpty()) childIdsByObject.put(childObj, childIds);
        }
        return childIdsByObject;
    }

    private static Map<String, ChildRelationInfo> buildChildRelationMap(
        List<TEKCO_AnonymizationFieldConfig__mdt> configs
    ) {
        Map<String, List<TEKCO_AnonymizationFieldConfig__mdt>> configsByObject =
            new Map<String, List<TEKCO_AnonymizationFieldConfig__mdt>>();
        for (TEKCO_AnonymizationFieldConfig__mdt fc : configs) {
            if (!configsByObject.containsKey(fc.TEKCO_ObjectApiName__c)) {
                configsByObject.put(fc.TEKCO_ObjectApiName__c, new List<TEKCO_AnonymizationFieldConfig__mdt>());
            }
            configsByObject.get(fc.TEKCO_ObjectApiName__c).add(fc);
        }

        Map<String, ChildRelationInfo> result = new Map<String, ChildRelationInfo>();
        for (TEKCO_AnonymizationFieldConfig__mdt fc : configs) {
            if (String.isBlank(fc.TEKCO_ParentObjectApiName__c)
                    || String.isBlank(fc.TEKCO_ParentLookupFieldApiName__c)) continue;
            String childObj = fc.TEKCO_ObjectApiName__c;
            if (result.containsKey(childObj)) continue;
            ChildRelationInfo rel  = new ChildRelationInfo();
            rel.parentObjectApiName = fc.TEKCO_ParentObjectApiName__c;
            rel.parentLookupField   = fc.TEKCO_ParentLookupFieldApiName__c;
            rel.additionalFilter    = TEKCO_AnonymizationScopeQueryBuilder.combineAdditionalFilters(
                configsByObject.get(childObj)
            );
            result.put(childObj, rel);
        }
        return result;
    }

    private static List<Id> resolveChildIds(
        String childObjectApiName, ChildRelationInfo rel, List<Id> parentIds, Integer maxRows
    ) {
        try { Schema.describeSObjects(new List<String>{ childObjectApiName }); }
        catch (Exception e) { return new List<Id>(); }
        List<Id> childIds = new List<Id>();
        try {
            List<SObject> children = Database.query(
                'SELECT Id FROM ' + childObjectApiName
                + ' WHERE ' + rel.parentLookupField + ' IN :parentIds'
                + (rel.additionalFilter == null ? '' : ' AND ' + rel.additionalFilter)
                + (maxRows == null ? '' : ' LIMIT ' + maxRows)
            );
            for (SObject child : children) childIds.add(child.Id);
        } catch (Exception e) { }
        return childIds;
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
            Map<String, List<Id>> directIdsByObject = resolveDirectIds(
                rawIds, resolveMode, targetObject, externalIdField, new List<String>()
            );

            List<Id> idsForObject = idsForPreview(directIdsByObject, objectApiName);

            return TEKCO_AnonymizationPreviewService.previewByIds(
                objectApiName, idsForObject, excludedFields, sampleSize
            );
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw TEKCO_AnonymizationGuard.rejection('Preview failed: ' + e.getMessage());
        }
    }

    private static List<Id> idsForPreview(
        Map<String, List<Id>> directIdsByObject, String objectApiName
    ) {
        for (String obj : directIdsByObject.keySet()) {
            if (obj.equalsIgnoreCase(objectApiName)) return directIdsByObject.get(obj);
        }

        Map<String, ChildRelationInfo> childRelByObject = buildChildRelationMap(loadAllActiveConfigs());
        for (String childObj : childRelByObject.keySet()) {
            if (!childObj.equalsIgnoreCase(objectApiName)) continue;
            ChildRelationInfo rel = childRelByObject.get(childObj);
            List<Id> parentIds = directIdsByObject.get(rel.parentObjectApiName);
            if (parentIds == null || parentIds.isEmpty()) return new List<Id>();
            return resolveChildIds(
                childObj, rel, parentIds, TEKCO_AnonymizationPreviewService.MAX_SAMPLE_SIZE
            );
        }
        return new List<Id>();
    }

    private class ChildRelationInfo {
        String parentObjectApiName;
        String parentLookupField;
        String additionalFilter;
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