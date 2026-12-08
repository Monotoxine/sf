/**
 * @description Loads the TEKCO_AnonymizationOrgConfig__mdt record matching the current org's domain,
 *              or a default TEKCO config when none matches.
 */
public inherited sharing class TEKCO_AnonymizationOrgConfigService {

    public class OrgConfig {
        public String  orgDomain;
        public String  functionalIdField;
        public String  bypassObjectApiName;
        public String  brandObjectApiName;
        public String  brandCodeField;
        public String  brandCountryField;
        public String  brandLookupFieldOnRecord;
        public String  externalIdFields;

        public Boolean usesBrandObject() {
            return String.isNotBlank(brandObjectApiName);
        }
    }

    private static OrgConfig cachedConfig;

    public static OrgConfig getConfig() {
        if (cachedConfig != null) return cachedConfig;

        String currentDomain = '';
        try {
            currentDomain = URL.getOrgDomainUrl().getHost().substringBefore('.');
        } catch (Exception e) {
            currentDomain = '';
        }

        TEKCO_AnonymizationOrgConfig__mdt mdtRecord = null;
        if (String.isNotBlank(currentDomain)) {
            List<TEKCO_AnonymizationOrgConfig__mdt> records = [
                SELECT
                    TEKCO_OrgDomain__c,
                    TEKCO_FunctionalIdField__c,
                    TEKCO_BypassObjectApiName__c,
                    TEKCO_BrandObjectApiName__c,
                    TEKCO_BrandCodeField__c,
                    TEKCO_BrandCountryField__c,
                    TEKCO_BrandLookupFieldOnRecord__c,
                    TEKCO_ExternalIdFields__c
                FROM TEKCO_AnonymizationOrgConfig__mdt
                WHERE TEKCO_OrgDomain__c = :currentDomain
                LIMIT 1
            ];
            if (!records.isEmpty()) mdtRecord = records[0];
        }

        OrgConfig cfg = new OrgConfig();
        cfg.orgDomain = currentDomain;

        if (mdtRecord != null) {
            cfg.functionalIdField          = mdtRecord.TEKCO_FunctionalIdField__c;
            cfg.bypassObjectApiName        = mdtRecord.TEKCO_BypassObjectApiName__c;
            cfg.brandObjectApiName         = mdtRecord.TEKCO_BrandObjectApiName__c;
            cfg.brandCodeField             = mdtRecord.TEKCO_BrandCodeField__c;
            cfg.brandCountryField          = mdtRecord.TEKCO_BrandCountryField__c;
            cfg.brandLookupFieldOnRecord   = mdtRecord.TEKCO_BrandLookupFieldOnRecord__c;
            cfg.externalIdFields           = mdtRecord.TEKCO_ExternalIdFields__c;
        } else {
            // Default: TEKCO standard config
            cfg.functionalIdField          = 'TEKCO_FunctionalId__c';
            cfg.bypassObjectApiName        = 'TEKCO_BypassSettings__c';
            cfg.brandObjectApiName         = null;
            cfg.brandCodeField             = null;
            cfg.brandCountryField          = null;
            cfg.brandLookupFieldOnRecord   = null;
            cfg.externalIdFields           = 'TEKCO_DataMigrationId__c,TEKCO_ExternalId__c,TEKCO_FhirId__c';
        }

        cachedConfig = cfg;
        return cachedConfig;
    }

    @TestVisible
    private static void resetCache() {
        cachedConfig = null;
        describeCache = new Map<String, Schema.DescribeSObjectResult>();
        countriesByBrandsKey = new Map<String, List<String>>();
        externalIdFieldsCache = new Map<String, List<String>>();
    }

    @TestVisible
    private static void setConfigForTest(OrgConfig cfg) {
        cachedConfig = cfg;
        externalIdFieldsCache = new Map<String, List<String>>();
    }

    public class ProductionOrgException extends Exception {}

    @TestVisible public static Boolean isSandboxCached = null;

    public static void assertIsSandbox() {
        if (isSandboxCached == null) {
            Organization org = [SELECT IsSandbox FROM Organization LIMIT 1];
            isSandboxCached = org.IsSandbox;
        }
        if (!isSandboxCached) {
            throw new ProductionOrgException(
                'ABORT: Data anonymization is not allowed on Production orgs. ' +
                'This operation has been blocked. No data was modified.'
            );
        }
    }

    private static Map<String, Schema.DescribeSObjectResult> describeCache =
        new Map<String, Schema.DescribeSObjectResult>();

    private static Schema.DescribeSObjectResult getDescribe(String objectApiName) {
        if (String.isBlank(objectApiName)) return null;
        String key = objectApiName.toLowerCase();
        if (describeCache.containsKey(key)) return describeCache.get(key);
        Schema.DescribeSObjectResult describeResult = null;
        try {
            describeResult = Schema.describeSObjects(new List<String>{ objectApiName })[0];
        } catch (Exception e) {
            describeResult = null;
        }
        describeCache.put(key, describeResult);
        return describeResult;
    }

    public static Boolean hasObject(String objectApiName) {
        return getDescribe(objectApiName) != null;
    }

    public static Schema.SObjectType getSObjectType(String objectApiName) {
        Schema.DescribeSObjectResult describeResult = getDescribe(objectApiName);
        return describeResult == null ? null : describeResult.getSObjectType();
    }

    public static Map<String, Schema.SObjectField> getFieldMap(String objectApiName) {
        Schema.DescribeSObjectResult describeResult = getDescribe(objectApiName);
        return describeResult == null ? null : describeResult.fields.getMap();
    }

    public static Boolean hasField(String objectApiName, String fieldApiName) {
        if (String.isBlank(fieldApiName)) return false;
        Map<String, Schema.SObjectField> fields = getFieldMap(objectApiName);
        return fields != null && fields.containsKey(fieldApiName.toLowerCase());
    }

    private static Map<String, List<String>> externalIdFieldsCache = new Map<String, List<String>>();

    public static List<String> getExternalIdFieldsOn(String objectApiName) {
        List<String> cached = externalIdFieldsCache.get(objectApiName);
        if (cached != null) return cached;

        List<String> result = new List<String>();
        String configured = getConfig().externalIdFields;
        if (String.isNotBlank(configured)) {
            for (String raw : configured.split(',')) {
                String trimmed = raw.trim();
                if (String.isNotBlank(trimmed) && hasField(objectApiName, trimmed)) {
                    result.add(trimmed);
                }
            }
        }
        externalIdFieldsCache.put(objectApiName, result);
        return result;
    }

    @TestVisible
    private static final String COUNTRY_BRAND_OBJECT        = 'TEKCO_CountryBrandSetting__mdt';
    @TestVisible
    private static final String COUNTRY_BRAND_COUNTRY_FIELD = 'TEKCO_Country__c';
    @TestVisible
    private static final String COUNTRY_BRAND_BRAND_FIELD   = 'TEKCO_Brand__c';

    private static Map<String, List<String>> countriesByBrandsKey = new Map<String, List<String>>();

    public static List<String> getCountriesForBrands(List<String> brands) {
        if (brands == null || brands.isEmpty()) return new List<String>();

        List<String> sortedBrands = new List<String>(brands);
        sortedBrands.sort();
        String cacheKey = String.join(sortedBrands, '|');
        if (countriesByBrandsKey.containsKey(cacheKey)) return countriesByBrandsKey.get(cacheKey);

        List<String> countries = resolveCountriesForBrands(brands);
        countriesByBrandsKey.put(cacheKey, countries);
        return countries;
    }

    private static List<String> resolveCountriesForBrands(List<String> brands) {
        OrgConfig cfg = getConfig();

        if (cfg.usesBrandObject()) {
            if (String.isBlank(cfg.brandCodeField) || String.isBlank(cfg.brandCountryField)) {
                return new List<String>();
            }
            return queryCountryColumn(
                cfg.brandObjectApiName, cfg.brandCodeField, cfg.brandCountryField, brands
            );
        }

        if (!hasObject(COUNTRY_BRAND_OBJECT)) return new List<String>();
        return queryCountryColumn(
            COUNTRY_BRAND_OBJECT, COUNTRY_BRAND_BRAND_FIELD, COUNTRY_BRAND_COUNTRY_FIELD, brands
        );
    }

    public static String buildBrandCondition(String objectApiName, List<String> selectedBrands) {
        if (selectedBrands == null || selectedBrands.isEmpty()) return null;
        List<String> brands = realBrands(selectedBrands);
        Boolean noBrand = selectedBrands.contains(NO_BRAND);

        String brandPath = brandFieldPath(objectApiName);
        if (brandPath != null) {
            String nullField = brandPath.contains('.')
                ? brandPath.substringBefore('.').replaceAll('__r$', '__c')
                : brandPath;
            return valueCondition(brandPath, nullField, brands, noBrand);
        }
        if (getConfig().usesBrandObject()) return null;
        if (hasField(objectApiName, 'TEKCO_Country__c')) {
            return valueCondition('TEKCO_Country__c', 'TEKCO_Country__c', getCountriesForBrands(brands), noBrand);
        }
        return null;
    }

    public static String brandFieldPath(String objectApiName) {
        OrgConfig cfg = getConfig();
        if (cfg.usesBrandObject()) {
            if (String.isBlank(cfg.brandLookupFieldOnRecord) || String.isBlank(cfg.brandCodeField)) return null;
            String lookupFieldApiName = cfg.brandLookupFieldOnRecord.replaceAll('__r$', '__c');
            if (!leadsTo(objectApiName, lookupFieldApiName, cfg.brandObjectApiName)) return null;
            return cfg.brandLookupFieldOnRecord + '.' + cfg.brandCodeField;
        }
        return hasField(objectApiName, BRAND_FIELD) ? BRAND_FIELD : null;
    }

    public static Boolean leadsTo(String objectApiName, String path, String targetObjectApiName) {
        if (String.isBlank(path) || String.isBlank(targetObjectApiName)) return false;
        Set<String> currentObjects = new Set<String>{ objectApiName };
        List<String> segments = path.split('\\.');
        for (Integer i = 0; i < segments.size() - 1; i++) {
            Set<String> next = new Set<String>();
            for (String obj : currentObjects) {
                Map<String, Schema.SObjectField> fields = getFieldMap(obj);
                if (fields == null) continue;
                for (Schema.SObjectField f : fields.values()) {
                    Schema.DescribeFieldResult d = f.getDescribe();
                    if (!segments[i].equalsIgnoreCase(d.getRelationshipName())) continue;
                    for (Schema.SObjectType target : d.getReferenceTo()) {
                        next.add(target.getDescribe().getName());
                    }
                }
            }
            currentObjects = next;
        }
        String lastField = segments[segments.size() - 1].toLowerCase();
        for (String obj : currentObjects) {
            Map<String, Schema.SObjectField> fields = getFieldMap(obj);
            if (fields == null || !fields.containsKey(lastField)) continue;
            for (Schema.SObjectType target : fields.get(lastField).getDescribe().getReferenceTo()) {
                if (target.getDescribe().getName().equalsIgnoreCase(targetObjectApiName)) return true;
            }
        }
        return false;
    }

    public static String brandOf(SObject record) {
        String brandPath = brandFieldPath(String.valueOf(record.getSObjectType()));
        if (brandPath == null) return NO_BRAND;
        Object value;
        try {
            SObject holder = record;
            List<String> parts = brandPath.split('\\.');
            for (Integer i = 0; i < parts.size() - 1 && holder != null; i++) {
                holder = holder.getSObject(parts[i]);
            }
            value = holder == null ? null : holder.get(parts[parts.size() - 1]);
        } catch (SObjectException e) {
            value = null;
        }
        return value == null || String.isBlank(String.valueOf(value)) ? NO_BRAND : String.valueOf(value);
    }

    public static final String NO_RECORD_CONDITION = 'Id = null';
    public static final String BRAND_FIELD         = 'TEKCO_Brand__c';

    public static Boolean hasRecordTypes(String objectApiName) {
        return hasField(objectApiName, 'recordtypeid');
    }

    public static final String NO_BRAND = '(No brand)';

    public static List<String> realBrands(List<String> selectedBrands) {
        List<String> brands = new List<String>();
        if (selectedBrands == null) return brands;
        for (String brand : selectedBrands) {
            if (brand != NO_BRAND) brands.add(brand);
        }
        return brands;
    }

    public static String valueCondition(String field, String nullField, List<String> values, Boolean noValue) {
        List<String> terms = new List<String>();
        if (values != null && !values.isEmpty()) terms.add(field + ' IN (' + toInClause(values) + ')');
        if (noValue == true) terms.add(nullField + ' = null');
        if (terms.isEmpty()) return NO_RECORD_CONDITION;
        return terms.size() == 1 ? terms[0] : '(' + String.join(terms, ' OR ') + ')';
    }

    public static String toInClause(List<String> values) {
        List<String> escaped = new List<String>();
        for (String value : values) {
            escaped.add('\'' + String.escapeSingleQuotes(value) + '\'');
        }
        return String.join(escaped, ', ');
    }

    private static List<String> queryCountryColumn(
        String sourceObject, String brandField, String countryField, List<String> brands
    ) {
        Set<String> countries = new Set<String>();
        String soql = 'SELECT ' + countryField
            + ' FROM ' + sourceObject
            + ' WHERE ' + brandField + ' IN :brands'
            + ' AND ' + countryField + ' != null';
        for (SObject record : Database.queryWithBinds(
                soql,
                new Map<String, Object>{ 'brands' => brands },
                AccessLevel.SYSTEM_MODE)) {
            Object country = record.get(countryField);
            if (country != null) countries.add(String.valueOf(country));
        }
        return new List<String>(countries);
    }
}