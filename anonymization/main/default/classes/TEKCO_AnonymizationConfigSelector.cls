public inherited sharing class TEKCO_AnonymizationConfigSelector {

    private static Map<String, List<TEKCO_AnonymizationFieldConfig__mdt>> activeConfigsCache =
        new Map<String, List<TEKCO_AnonymizationFieldConfig__mdt>>();
    private static Map<String, TEKCO_AnonymizationPattern__mdt> patternMapCache;
    private static Map<String, String> configuredObjectsCache;

    public static List<TEKCO_AnonymizationFieldConfig__mdt> activeConfigs(List<String> objectApiNames) {
        Boolean allObjects = objectApiNames == null || objectApiNames.isEmpty();
        String cacheKey = allObjects ? '*' : String.join(objectApiNames, '|');
        if (activeConfigsCache.containsKey(cacheKey)) return activeConfigsCache.get(cacheKey);

        List<TEKCO_AnonymizationFieldConfig__mdt> result = allObjects
            ? [
                SELECT DeveloperName, MasterLabel, TEKCO_ObjectApiName__c, TEKCO_FieldApiName__c,
                       TEKCO_PatternType__c, TEKCO_IsActive__c, TEKCO_RecordTypeDeveloperName__c,
                       TEKCO_DeleteHistory__c, TEKCO_AdditionalFilter__c,
                       TEKCO_ParentObjectApiName__c, TEKCO_ParentLookupFieldApiName__c
                FROM TEKCO_AnonymizationFieldConfig__mdt
                WHERE TEKCO_IsActive__c = true
                ORDER BY TEKCO_ObjectApiName__c, TEKCO_FieldApiName__c
            ]
            : [
                SELECT DeveloperName, MasterLabel, TEKCO_ObjectApiName__c, TEKCO_FieldApiName__c,
                       TEKCO_PatternType__c, TEKCO_IsActive__c, TEKCO_RecordTypeDeveloperName__c,
                       TEKCO_DeleteHistory__c, TEKCO_AdditionalFilter__c,
                       TEKCO_ParentObjectApiName__c, TEKCO_ParentLookupFieldApiName__c
                FROM TEKCO_AnonymizationFieldConfig__mdt
                WHERE TEKCO_IsActive__c = true AND TEKCO_ObjectApiName__c IN :objectApiNames
                ORDER BY TEKCO_ObjectApiName__c, TEKCO_FieldApiName__c
            ];
        activeConfigsCache.put(cacheKey, result);
        return result;
    }

    public static List<TEKCO_AnonymizationFieldConfig__mdt> scopedConfigs(
        List<String> objectApiNames, List<String> selectedRecordTypes, Set<String> excludedKeys
    ) {
        return withoutExcluded(filterByRecordTypes(activeConfigs(objectApiNames), selectedRecordTypes), excludedKeys);
    }

    public static Map<String, List<TEKCO_AnonymizationFieldConfig__mdt>> byObject(
        List<TEKCO_AnonymizationFieldConfig__mdt> configs
    ) {
        Map<String, List<TEKCO_AnonymizationFieldConfig__mdt>> grouped =
            new Map<String, List<TEKCO_AnonymizationFieldConfig__mdt>>();
        for (TEKCO_AnonymizationFieldConfig__mdt config : configs) {
            if (String.isBlank(config.TEKCO_ObjectApiName__c)) continue;
            if (!grouped.containsKey(config.TEKCO_ObjectApiName__c)) {
                grouped.put(config.TEKCO_ObjectApiName__c, new List<TEKCO_AnonymizationFieldConfig__mdt>());
            }
            grouped.get(config.TEKCO_ObjectApiName__c).add(config);
        }
        return grouped;
    }

    public static Map<String, Set<String>> recordTypesByObject(List<String> objectApiNames) {
        Map<String, Set<String>> byLowerObject = new Map<String, Set<String>>();
        for (String objectApiName : objectApiNames) byLowerObject.put(objectApiName.toLowerCase(), new Set<String>());
        for (TEKCO_AnonymizationFieldConfig__mdt config : activeConfigs(objectApiNames)) {
            Set<String> recordTypes = byLowerObject.get(config.TEKCO_ObjectApiName__c.toLowerCase());
            if (recordTypes != null) recordTypes.addAll(recordTypesOf(config));
        }
        return byLowerObject;
    }

    public static List<TEKCO_AnonymizationFieldConfig__mdt> loadFieldConfigsByDevNames(
        List<String> devNames
    ) {
        List<TEKCO_AnonymizationFieldConfig__mdt> result = new List<TEKCO_AnonymizationFieldConfig__mdt>();
        if (devNames == null || devNames.isEmpty()) return result;
        Set<String> wanted = new Set<String>(devNames);
        for (TEKCO_AnonymizationFieldConfig__mdt config : activeConfigs(null)) {
            if (wanted.contains(config.DeveloperName)) result.add(config);
        }
        return result;
    }

    public static TEKCO_AnonymizationFieldConfig__mdt configByDevName(String developerName) {
        List<TEKCO_AnonymizationFieldConfig__mdt> configs =
            loadFieldConfigsByDevNames(new List<String>{ developerName });
        return configs.isEmpty() ? null : configs[0];
    }

    public static Map<String, TEKCO_AnonymizationPattern__mdt> buildPatternMap() {
        if (patternMapCache != null) return patternMapCache;
        Map<String, TEKCO_AnonymizationPattern__mdt> result =
            new Map<String, TEKCO_AnonymizationPattern__mdt>();
        for (TEKCO_AnonymizationPattern__mdt p : [
            SELECT DeveloperName, TEKCO_Description__c, TEKCO_ExternalIdField__c,
                   TEKCO_BaseEmail__c, TEKCO_SsnLength__c, TEKCO_IsActive__c,
                   TEKCO_RegexFind__c, TEKCO_RegexReplace__c
            FROM TEKCO_AnonymizationPattern__mdt WHERE TEKCO_IsActive__c = true
        ]) {
            result.put(p.DeveloperName, p);
        }
        patternMapCache = result;
        return result;
    }

    public static Map<String, String> configuredObjectsByLower() {
        if (configuredObjectsCache != null) return configuredObjectsCache;
        Map<String, String> result = new Map<String, String>();
        for (TEKCO_AnonymizationFieldConfig__mdt fc : activeConfigs(null)) {
            if (String.isNotBlank(fc.TEKCO_ObjectApiName__c)) {
                result.put(fc.TEKCO_ObjectApiName__c.toLowerCase(), fc.TEKCO_ObjectApiName__c);
            }
        }
        configuredObjectsCache = result;
        return result;
    }

    public static List<String> configuredObjects() {
        List<String> sorted = new List<String>(configuredObjectsByLower().values());
        sorted.sort();
        return sorted;
    }

    public static List<String> parentlessObjects() {
        Set<String> seen = new Set<String>();
        for (TEKCO_AnonymizationFieldConfig__mdt fc : activeConfigs(null)) {
            if (String.isNotBlank(fc.TEKCO_ObjectApiName__c) && String.isBlank(fc.TEKCO_ParentObjectApiName__c)) {
                seen.add(fc.TEKCO_ObjectApiName__c);
            }
        }
        List<String> sorted = new List<String>(seen);
        sorted.sort();
        return sorted;
    }

    public static String configKey(TEKCO_AnonymizationFieldConfig__mdt config) {
        if (config == null) return '';
        return config.DeveloperName;
    }

    public static List<TEKCO_AnonymizationFieldConfig__mdt> withoutExcluded(
        List<TEKCO_AnonymizationFieldConfig__mdt> configs, Set<String> excludedKeys
    ) {
        if (excludedKeys == null || excludedKeys.isEmpty()) return configs;
        List<TEKCO_AnonymizationFieldConfig__mdt> kept = new List<TEKCO_AnonymizationFieldConfig__mdt>();
        for (TEKCO_AnonymizationFieldConfig__mdt config : configs) {
            if (!excludedKeys.contains(configKey(config))) kept.add(config);
        }
        return kept;
    }

    /** Drops the rules that cover none of the selected record types; no selection keeps all. */
    public static List<TEKCO_AnonymizationFieldConfig__mdt> filterByRecordTypes(
        List<TEKCO_AnonymizationFieldConfig__mdt> configs, List<String> selectedRecordTypes
    ) {
        if (selectedRecordTypes == null || selectedRecordTypes.isEmpty()) return configs;
        Set<String> recordTypeFilter = new Set<String>(selectedRecordTypes);
        List<TEKCO_AnonymizationFieldConfig__mdt> kept = new List<TEKCO_AnonymizationFieldConfig__mdt>();
        for (TEKCO_AnonymizationFieldConfig__mdt config : configs) {
            Set<String> covered = recordTypesOf(config);
            if (covered.isEmpty()) {
                kept.add(config);
                continue;
            }
            covered.retainAll(recordTypeFilter);
            if (!covered.isEmpty()) kept.add(config);
        }
        return kept;
    }

    public static Set<String> recordTypesOf(TEKCO_AnonymizationFieldConfig__mdt config) {
        Set<String> recordTypes = new Set<String>();
        if (config == null || String.isBlank(config.TEKCO_RecordTypeDeveloperName__c)) {
            return recordTypes;
        }
        for (String name : config.TEKCO_RecordTypeDeveloperName__c.split(',')) {
            String trimmed = name.trim();
            if (String.isNotBlank(trimmed)) recordTypes.add(trimmed);
        }
        return recordTypes;
    }

    public static Boolean isRecordTypeScoped(TEKCO_AnonymizationFieldConfig__mdt config) {
        return !recordTypesOf(config).isEmpty();
    }

    public static Boolean appliesToRecordType(TEKCO_AnonymizationFieldConfig__mdt config, String recordTypeDevName) {
        Set<String> covered = recordTypesOf(config);
        return covered.isEmpty() || (recordTypeDevName != null && covered.contains(recordTypeDevName));
    }

    public static String emailMessagePatternOf(List<TEKCO_AnonymizationFieldConfig__mdt> configs) {
        if (configs == null) return null;
        for (TEKCO_AnonymizationFieldConfig__mdt config : configs) {
            if (TEKCO_AnonymizationPatternService.isEmailMessagePattern(config.TEKCO_PatternType__c)) {
                return config.TEKCO_PatternType__c;
            }
        }
        return null;
    }

    public static List<String> toDevNames(List<TEKCO_AnonymizationFieldConfig__mdt> configs) {
        List<String> names = new List<String>();
        if (configs == null) return names;
        for (TEKCO_AnonymizationFieldConfig__mdt c : configs) {
            if (String.isNotBlank(c.DeveloperName)) names.add(c.DeveloperName);
        }
        return names;
    }
}
