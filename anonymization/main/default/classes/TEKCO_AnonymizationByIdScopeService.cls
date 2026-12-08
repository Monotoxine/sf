public with sharing class TEKCO_AnonymizationByIdScopeService {

    public static final String MODE_EXTERNAL_ID = 'EXTERNAL_ID';

    public class ChildRelation {
        public String parentObjectApiName;
        public String parentLookupField;
        public String additionalFilter;
    }

    public class Scope {
        public Map<String, List<Id>> parsedIdsByObject = new Map<String, List<Id>>();
        public Map<String, List<Id>> directIdsByObject = new Map<String, List<Id>>();
        public Map<String, List<Id>> childIdsByObject  = new Map<String, List<Id>>();
        public Map<String, ChildRelation> childRelations = new Map<String, ChildRelation>();
        public List<String> invalidIds = new List<String>();

        public Map<String, List<Id>> allIdsByObject() {
            Map<String, Set<Id>> unique = new Map<String, Set<Id>>();
            for (Map<String, List<Id>> source : new List<Map<String, List<Id>>>{ directIdsByObject, childIdsByObject }) {
                for (String obj : source.keySet()) {
                    if (!unique.containsKey(obj)) unique.put(obj, new Set<Id>());
                    unique.get(obj).addAll(source.get(obj));
                }
            }
            Map<String, List<Id>> all = new Map<String, List<Id>>();
            for (String obj : unique.keySet()) all.put(obj, new List<Id>(unique.get(obj)));
            return all;
        }

        public Integer totalRecords() {
            Integer total = 0;
            for (List<Id> ids : allIdsByObject().values()) total += ids.size();
            return total;
        }
    }

    public static Scope resolve(List<String> rawIds, String resolveMode, String targetObject, String externalIdField) {
        Scope scope = new Scope();
        if (rawIds == null || rawIds.isEmpty()) return scope;

        scope.parsedIdsByObject = resolveDirectIds(rawIds, resolveMode, targetObject, externalIdField, scope.invalidIds);
        Set<String> configuredObjects = TEKCO_AnonymizationConfigSelector.configuredObjectsByLower().keySet();
        for (String obj : scope.parsedIdsByObject.keySet()) {
            List<Id> ids = scope.parsedIdsByObject.get(obj);
            if (configuredObjects.contains(obj.toLowerCase())) {
                scope.directIdsByObject.put(obj, ids);
            } else {
                for (Id id : ids) scope.invalidIds.add(String.valueOf(id) + ' (' + obj + ' — not configured)');
            }
        }

        scope.childRelations = childRelations();
        for (String childObj : scope.childRelations.keySet()) {
            ChildRelation rel = scope.childRelations.get(childObj);
            List<Id> parentIds = scope.parsedIdsByObject.get(rel.parentObjectApiName);
            if (parentIds == null || parentIds.isEmpty()) continue;
            List<Id> childIds = childIds(childObj, rel, parentIds, null);
            if (!childIds.isEmpty()) scope.childIdsByObject.put(childObj, childIds);
        }
        return scope;
    }

    public static List<Id> idsForPreview(
        List<String> rawIds, String resolveMode, String targetObject, String externalIdField, String objectApiName
    ) {
        Map<String, List<Id>> parsedIdsByObject =
            resolveDirectIds(rawIds, resolveMode, targetObject, externalIdField, new List<String>());
        for (String obj : parsedIdsByObject.keySet()) {
            if (obj.equalsIgnoreCase(objectApiName)) return parsedIdsByObject.get(obj);
        }

        Map<String, ChildRelation> relations = childRelations();
        for (String childObj : relations.keySet()) {
            if (!childObj.equalsIgnoreCase(objectApiName)) continue;
            ChildRelation rel = relations.get(childObj);
            List<Id> parentIds = parsedIdsByObject.get(rel.parentObjectApiName);
            if (parentIds == null || parentIds.isEmpty()) return new List<Id>();
            return childIds(childObj, rel, parentIds, TEKCO_AnonymizationPreviewService.MAX_SAMPLE_SIZE);
        }
        return new List<Id>();
    }

    public static List<String> brandsOf(Map<String, List<Id>> idsByObject) {
        Set<String> brands = new Set<String>();
        for (String obj : idsByObject.keySet()) {
            String brandPath = TEKCO_AnonymizationOrgConfigService.brandFieldPath(obj);
            if (brandPath == null) continue;
            List<Id> ids = idsByObject.get(obj);
            for (SObject record : Database.query(TEKCO_AnonymizationScopeQueryBuilder.buildByIdScopeQuery(
                obj, new Set<String>{ brandPath }, 'ids'
            ))) {
                String brand = TEKCO_AnonymizationOrgConfigService.brandOf(record);
                if (brand != TEKCO_AnonymizationOrgConfigService.NO_BRAND) brands.add(brand);
            }
        }
        List<String> sorted = new List<String>(brands);
        sorted.sort();
        return sorted;
    }

    public static List<String> externalIdFields(String objectApiName) {
        if (String.isBlank(objectApiName)) return new List<String>();
        List<String> fields = new List<String>(TEKCO_AnonymizationScopeQueryBuilder.externalIdFieldsFor(
            objectApiName,
            TEKCO_AnonymizationConfigSelector.activeConfigs(new List<String>{ objectApiName }),
            TEKCO_AnonymizationConfigSelector.buildPatternMap()
        ));
        fields.sort();
        return fields;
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

    private static Map<String, List<Id>> parseAndGroupIds(List<String> rawIds, List<String> invalidOut) {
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

    private static Map<String, List<Id>> resolveByExternalIds(
        List<String> rawValues, String objectApiName, String fieldApiName, List<String> invalidOut
    ) {
        Map<String, List<Id>> result = new Map<String, List<Id>>();
        String canonicalObject = TEKCO_AnonymizationGuard.requireConfiguredObject(objectApiName);
        TEKCO_AnonymizationGuard.requireFieldOnObject(canonicalObject, fieldApiName);
        Set<String> values = new Set<String>();
        for (String raw : rawValues) {
            if (String.isNotBlank(raw)) values.add(raw.trim());
        }
        try {
            List<Id> ids = new List<Id>();
            Set<String> matched = new Set<String>();
            for (SObject r : Database.query(
                TEKCO_AnonymizationScopeQueryBuilder.buildExternalIdQuery(canonicalObject, fieldApiName, 'values')
            )) {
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

    private static Map<String, ChildRelation> childRelations() {
        List<TEKCO_AnonymizationFieldConfig__mdt> configs = TEKCO_AnonymizationConfigSelector.activeConfigs(null);
        Map<String, List<TEKCO_AnonymizationFieldConfig__mdt>> configsByObject =
            TEKCO_AnonymizationConfigSelector.byObject(configs);

        Map<String, ChildRelation> result = new Map<String, ChildRelation>();
        for (TEKCO_AnonymizationFieldConfig__mdt fc : configs) {
            if (String.isBlank(fc.TEKCO_ObjectApiName__c)
                    || String.isBlank(fc.TEKCO_ParentObjectApiName__c)
                    || String.isBlank(fc.TEKCO_ParentLookupFieldApiName__c)) continue;
            String childObj = fc.TEKCO_ObjectApiName__c;
            if (result.containsKey(childObj)) continue;
            ChildRelation rel       = new ChildRelation();
            rel.parentObjectApiName = fc.TEKCO_ParentObjectApiName__c;
            rel.parentLookupField   = fc.TEKCO_ParentLookupFieldApiName__c;
            rel.additionalFilter    = TEKCO_AnonymizationScopeQueryBuilder.combineAdditionalFilters(
                configsByObject.get(childObj)
            );
            result.put(childObj, rel);
        }
        return result;
    }

    private static List<Id> childIds(String childObjectApiName, ChildRelation rel, List<Id> parentIds, Integer maxRows) {
        List<Id> ids = new List<Id>();
        if (!TEKCO_AnonymizationOrgConfigService.hasObject(childObjectApiName)) return ids;
        try {
            for (SObject child : Database.query(TEKCO_AnonymizationScopeQueryBuilder.buildChildIdQuery(
                childObjectApiName, rel.parentLookupField, rel.additionalFilter, 'parentIds', maxRows
            ))) {
                ids.add(child.Id);
            }
        } catch (Exception e) { }
        return ids;
    }
}
