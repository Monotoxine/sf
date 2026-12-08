public inherited sharing class TEKCO_AnonymizationScopeQueryBuilder {

    @TestVisible
    private static final String NO_RECORD_CONDITION = 'Id = null';
    public static final String EMPTY_LOCATOR_QUERY = 'SELECT Id FROM User WHERE Id = null';

    private static final String CUSTOM_OBJECT_SUFFIX = '__c';

    public class FieldSelection {
        public Set<String>  fields               = new Set<String>{ 'Id' };
        public List<TEKCO_AnonymizationFieldConfig__mdt> validConfigs =
            new List<TEKCO_AnonymizationFieldConfig__mdt>();
        public Boolean      needsRecordTypeId    = false;
        public List<String> errors               = new List<String>();
    }

    public static FieldSelection buildFieldSelection(
        String objectApiName,
        List<TEKCO_AnonymizationFieldConfig__mdt> configs,
        Map<String, TEKCO_AnonymizationPattern__mdt> patternsByType
    ) {
        FieldSelection selection = new FieldSelection();
        Map<String, Schema.SObjectField> objectFieldMap =
            TEKCO_AnonymizationOrgConfigService.getFieldMap(objectApiName);
        if (objectFieldMap == null) {
            selection.errors.add(TEKCO_AnonymizationRunContext.OBJECT_NOT_FOUND + objectApiName);
            return selection;
        }
        if (configs == null) return selection;

        for (TEKCO_AnonymizationFieldConfig__mdt fc : configs) {
            String patternType  = fc.TEKCO_PatternType__c;
            String fieldApiName = fc.TEKCO_FieldApiName__c;

            if (TEKCO_AnonymizationPatternService.isContentDocPattern(patternType)) continue;

            if (String.isNotBlank(fieldApiName)
                    && !objectFieldMap.containsKey(fieldApiName.toLowerCase())) {
                selection.errors.add('Field not found on ' + objectApiName + ', skipped: ' + fieldApiName);
                continue;
            }

            selection.validConfigs.add(fc);
            if (String.isNotBlank(fieldApiName)) selection.fields.add(fieldApiName);

            if (patternType == TEKCO_AnonymizationPatternService.PATTERN_EMAIL_MESSAGE_LOREM) {
                selection.fields.add('Status');
            }

            if (patternType == TEKCO_AnonymizationPatternService.PATTERN_NAME_FIRST_LETTER) {
                String funcField = TEKCO_AnonymizationOrgConfigService.getConfig().functionalIdField;
                if (String.isNotBlank(funcField) && objectFieldMap.containsKey(funcField.toLowerCase())) {
                    selection.fields.add(funcField);
                }
            }

            if (patternType == TEKCO_AnonymizationPatternService.PATTERN_SSN_UNIQUE) {
                String brandPath = TEKCO_AnonymizationOrgConfigService.brandFieldPath(objectApiName);
                if (brandPath != null) selection.fields.add(brandPath);
            }

            if (TEKCO_AnonymizationConfigSelector.isRecordTypeScoped(fc)) {
                selection.needsRecordTypeId = true;
            }
        }

        selection.fields.addAll(externalIdFieldsFor(objectApiName, selection.validConfigs, patternsByType));

        if (selection.needsRecordTypeId) selection.fields.add('RecordTypeId');

        return selection;
    }

    public static Set<String> externalIdFieldsFor(
        String objectApiName,
        List<TEKCO_AnonymizationFieldConfig__mdt> configs,
        Map<String, TEKCO_AnonymizationPattern__mdt> patternsByType
    ) {
        Set<String> fields = new Set<String>();
        if (configs != null && patternsByType != null) {
            for (TEKCO_AnonymizationFieldConfig__mdt fc : configs) {
                TEKCO_AnonymizationPattern__mdt pattern = patternsByType.get(fc.TEKCO_PatternType__c);
                if (pattern != null && String.isNotBlank(pattern.TEKCO_ExternalIdField__c)
                        && TEKCO_AnonymizationOrgConfigService.hasField(objectApiName, pattern.TEKCO_ExternalIdField__c)) {
                    fields.add(pattern.TEKCO_ExternalIdField__c);
                }
            }
        }
        fields.addAll(TEKCO_AnonymizationOrgConfigService.getExternalIdFieldsOn(objectApiName));
        return fields;
    }

    public static String historyObjectNameFor(String objectApiName) {
        return objectApiName.endsWith(CUSTOM_OBJECT_SUFFIX)
            ? objectApiName.replace(CUSTOM_OBJECT_SUFFIX, '__History')
            : objectApiName + 'History';
    }

    public static String historyParentIdFieldFor(String objectApiName) {
        return objectApiName.endsWith(CUSTOM_OBJECT_SUFFIX) ? 'ParentId' : objectApiName + 'Id';
    }

    public static List<String> criteriaConditions(
        String objectApiName,
        List<String> selectedBrands,
        List<String> selectedRecordTypes,
        List<TEKCO_AnonymizationFieldConfig__mdt> configs,
        String additionalFilter
    ) {
        return new List<String>{
            brandCondition(objectApiName, selectedBrands, configs),
            recordTypeCondition(objectApiName, selectedRecordTypes, configs),
            additionalFilter
        };
    }

    public static String buildFieldScopeQuery(
        String objectApiName,
        Set<String> fields,
        List<String> selectedBrands,
        List<String> selectedRecordTypes,
        List<TEKCO_AnonymizationFieldConfig__mdt> configs,
        String additionalFilter
    ) {
        return selectClause(fields) + ' FROM ' + objectApiName + whereClause(
            criteriaConditions(objectApiName, selectedBrands, selectedRecordTypes, configs, additionalFilter)
        );
    }

    public static String buildCountQuery(
        String objectApiName,
        List<String> selectedBrands,
        List<String> selectedRecordTypes,
        List<TEKCO_AnonymizationFieldConfig__mdt> configs
    ) {
        return 'SELECT COUNT() FROM ' + objectApiName + whereClause(criteriaConditions(
            objectApiName, selectedBrands, selectedRecordTypes, configs, combineAdditionalFilters(configs)
        ));
    }

    public static final String FILTERED_BY_BRAND      = 'BRAND';
    public static final String FILTERED_BY_COUNTRY    = 'COUNTRY';
    public static final String FILTERED_BY_CASE_BRAND = 'CASE_BRAND';
    public static final String NOT_FILTERED           = 'NONE';

    public class BrandFilter {
        public String kind;
        public String condition;

        BrandFilter(String kind, String condition) {
            this.kind      = kind;
            this.condition = condition;
        }
    }

    /** The brand condition of a run; an EmailMessage without one falls back on its Case. */
    public static String brandCondition(
        String objectApiName, List<String> selectedBrands, List<TEKCO_AnonymizationFieldConfig__mdt> configs
    ) {
        BrandFilter filter = brandFilter(objectApiName, selectedBrands, configs);
        return filter == null ? null : filter.condition;
    }

    public static BrandFilter brandFilter(
        String objectApiName, List<String> selectedBrands, List<TEKCO_AnonymizationFieldConfig__mdt> configs
    ) {
        if (selectedBrands == null || selectedBrands.isEmpty()) return null;
        List<String> brands = TEKCO_AnonymizationOrgConfigService.realBrands(selectedBrands);
        Boolean noBrand = selectedBrands.contains(TEKCO_AnonymizationOrgConfigService.NO_BRAND);

        String brandPath = TEKCO_AnonymizationOrgConfigService.brandFieldPath(objectApiName);
        if (brandPath != null) {
            return new BrandFilter(FILTERED_BY_BRAND, brandPathCondition('', brandPath, brands, noBrand));
        }
        String countryField = TEKCO_AnonymizationOrgConfigService.getConfig().recordCountryField;
        if (String.isNotBlank(countryField) && TEKCO_AnonymizationOrgConfigService.hasField(objectApiName, countryField)) {
            return new BrandFilter(FILTERED_BY_COUNTRY, valueCondition(
                countryField, countryField, TEKCO_AnonymizationOrgConfigService.getCountriesForBrands(brands), noBrand
            ));
        }
        String caseBrandPath = TEKCO_AnonymizationOrgConfigService.brandFieldPath('Case');
        if (TEKCO_AnonymizationConfigSelector.emailMessagePatternOf(configs) != null && caseBrandPath != null) {
            return new BrandFilter(FILTERED_BY_CASE_BRAND, brandPathCondition('Parent.', caseBrandPath, brands, noBrand));
        }
        return new BrandFilter(NOT_FILTERED, null);
    }

    private static String brandPathCondition(String prefix, String brandPath, List<String> brands, Boolean noBrand) {
        String nullField = brandPath.contains('.')
            ? TEKCO_AnonymizationOrgConfigService.lookupFieldOf(brandPath.substringBefore('.'))
            : brandPath;
        return valueCondition(prefix + brandPath, prefix + nullField, brands, noBrand);
    }

    @TestVisible
    private static String valueCondition(String field, String nullField, List<String> values, Boolean noValue) {
        List<String> terms = new List<String>();
        if (values != null && !values.isEmpty()) terms.add(field + ' IN (' + toInClause(values) + ')');
        if (noValue == true) terms.add(nullField + ' = null');
        if (terms.isEmpty()) return NO_RECORD_CONDITION;
        return terms.size() == 1 ? terms[0] : '(' + String.join(terms, ' OR ') + ')';
    }

    public static String recordTypeCondition(
        String objectApiName,
        List<String> selectedRecordTypes,
        List<TEKCO_AnonymizationFieldConfig__mdt> configs
    ) {
        if (!TEKCO_AnonymizationOrgConfigService.hasRecordTypes(objectApiName)) return null;
        if (configs == null || configs.isEmpty()) return null;
        Set<String> named = new Set<String>();
        Boolean everyRuleScoped = true;
        for (TEKCO_AnonymizationFieldConfig__mdt fc : configs) {
            Set<String> ruleRecordTypes = TEKCO_AnonymizationConfigSelector.recordTypesOf(fc);
            if (ruleRecordTypes.isEmpty()) everyRuleScoped = false;
            named.addAll(ruleRecordTypes);
        }
        if (selectedRecordTypes == null || selectedRecordTypes.isEmpty()) {
            return everyRuleScoped ? recordTypeIn(named) : null;
        }
        Set<String> covered = everyRuleScoped
            ? new Set<String>(named)
            : TEKCO_AnonymizationOrgConfigService.recordTypeDevNames(objectApiName);
        covered.retainAll(new Set<String>(selectedRecordTypes));
        if (covered.isEmpty()) return everyRuleScoped ? recordTypeIn(named) : null;
        return recordTypeIn(covered);
    }

    private static String recordTypeIn(Set<String> recordTypes) {
        String inClause = escapedInClause(recordTypes);
        return inClause == null ? null : 'RecordType.DeveloperName IN (' + inClause + ')';
    }

    public static String combineAdditionalFilters(
        List<TEKCO_AnonymizationFieldConfig__mdt> retainedConfigs
    ) {
        if (retainedConfigs == null || retainedConfigs.isEmpty()) return null;

        Set<String> terms = new Set<String>();
        for (TEKCO_AnonymizationFieldConfig__mdt config : retainedConfigs) {
            if (config == null) continue;
            if (String.isBlank(config.TEKCO_AdditionalFilter__c)) return null;
            terms.add('(' + config.TEKCO_AdditionalFilter__c + ')');
        }
        if (terms.isEmpty()) return null;
        List<String> sorted = new List<String>(terms);
        sorted.sort();
        return '(' + String.join(sorted, ' OR ') + ')';
    }

    public static String buildByIdScopeQuery(
        String objectApiName, Set<String> fields, String idBindName
    ) {
        return selectClause(fields) + ' FROM ' + objectApiName + ' WHERE Id IN :' + idBindName;
    }

    public static String buildChildIdQuery(
        String childObjectApiName, String parentLookupField, String additionalFilter,
        String parentIdBindName, Integer maxRows
    ) {
        return 'SELECT Id FROM ' + childObjectApiName
            + whereClause(new List<String>{ parentLookupField + ' IN :' + parentIdBindName, additionalFilter })
            + (maxRows == null ? '' : ' LIMIT ' + maxRows);
    }

    public static String buildExternalIdQuery(String objectApiName, String fieldApiName, String valueBindName) {
        return 'SELECT Id, ' + fieldApiName + ' FROM ' + objectApiName
            + ' WHERE ' + fieldApiName + ' IN :' + valueBindName;
    }

    public static String buildContentDocScopeQuery(
        String objectApiName,
        List<String> selectedBrands,
        List<String> selectedRecordTypes,
        List<TEKCO_AnonymizationFieldConfig__mdt> configs,
        String additionalFilter
    ) {
        return buildFieldScopeQuery(
            objectApiName, new Set<String>{ 'Id' }, selectedBrands, selectedRecordTypes, configs, additionalFilter
        );
    }

    public static String buildSampleQuery(
        String objectApiName, Set<String> fields, List<String> conditions, Integer limitRows
    ) {
        return selectClause(fields) + ' FROM ' + objectApiName + whereClause(conditions) + ' LIMIT ' + limitRows;
    }

    public static String buildProbeQuery(String objectApiName, String condition, Integer limitRows) {
        return buildSampleQuery(objectApiName, new Set<String>{ 'Id' }, new List<String>{ condition }, limitRows);
    }

    public static String buildHistoryScopeQuery(
        String objectApiName,
        String historyObjectName,
        String parentIdFieldName,
        Set<String> historyFieldNames,
        List<String> selectedBrands,
        List<String> selectedRecordTypes,
        List<TEKCO_AnonymizationFieldConfig__mdt> configs,
        String additionalFilter
    ) {
        String fieldInClause = escapedInClause(historyFieldNames);
        if (fieldInClause == null) return null;

        return 'SELECT Id, Field, ' + parentIdFieldName + ' FROM ' + historyObjectName
            + ' WHERE Field IN (' + fieldInClause + ')'
            + ' AND ' + parentIdFieldName
            + ' IN (SELECT Id FROM ' + objectApiName + whereClause(criteriaConditions(
                objectApiName, selectedBrands, selectedRecordTypes, configs, additionalFilter
            )) + ')';
    }

    public static String buildHistoryByIdScopeQuery(
        String historyObjectName,
        String parentIdFieldName,
        Set<String> historyFieldNames,
        String idBindName
    ) {
        String fieldInClause = escapedInClause(historyFieldNames);
        if (fieldInClause == null) return null;

        return 'SELECT Id, Field, ' + parentIdFieldName + ' FROM ' + historyObjectName
            + ' WHERE Field IN (' + fieldInClause + ')'
            + ' AND ' + parentIdFieldName + ' IN :' + idBindName;
    }

    @TestVisible
    private static String toInClause(List<String> values) {
        List<String> escaped = new List<String>();
        for (String value : values) {
            escaped.add('\'' + String.escapeSingleQuotes(value) + '\'');
        }
        return String.join(escaped, ', ');
    }

    private static String escapedInClause(Set<String> values) {
        if (values == null || values.isEmpty()) return null;
        List<String> sorted = new List<String>(values);
        sorted.sort();
        return toInClause(sorted);
    }

    public static String selectClause(Set<String> fields) {
        List<String> sorted = new List<String>(fields);
        sorted.sort();
        return 'SELECT ' + String.join(sorted, ', ');
    }

    public static String whereClause(List<String> conditions) {
        List<String> kept = new List<String>();
        for (String c : conditions) {
            if (String.isNotBlank(c)) kept.add(c);
        }
        return kept.isEmpty() ? '' : ' WHERE ' + String.join(kept, ' AND ');
    }
}
