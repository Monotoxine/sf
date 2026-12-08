@isTest
private class TEKCO_AnonymizationOrgConfigServiceTest {

    private static final String UNKNOWN_OBJECT = 'TEKCO_NoSuchObject__c';

    private static TEKCO_AnonymizationOrgConfigService.OrgConfig tekcoModeConfig() {
        TEKCO_AnonymizationOrgConfigService.OrgConfig cfg =
            new TEKCO_AnonymizationOrgConfigService.OrgConfig();
        cfg.functionalIdField   = 'TEKCO_FunctionalId__c';
        cfg.bypassObjectApiName = 'TEKCO_BypassSettings__c';
        return cfg;
    }

    @isTest
    static void getConfig_returnsDefaultsWhenNoCmdtMatch() {
        TEKCO_AnonymizationOrgConfigService.resetCache();

        TEKCO_AnonymizationOrgConfigService.OrgConfig cfg = TEKCO_AnonymizationOrgConfigService.getConfig();

        System.assertNotEquals(null, cfg, 'Config must never be null');
        System.assertNotEquals(null, cfg.functionalIdField, 'Functional ID field must be set');
    }

    @isTest
    static void getConfig_cacheReturnsSameInstance() {
        TEKCO_AnonymizationOrgConfigService.resetCache();
        TEKCO_AnonymizationOrgConfigService.OrgConfig first  = TEKCO_AnonymizationOrgConfigService.getConfig();
        TEKCO_AnonymizationOrgConfigService.OrgConfig second = TEKCO_AnonymizationOrgConfigService.getConfig();
        System.assert(first === second, 'Both calls must return the exact same cached instance');
    }

    @isTest
    static void resetCache_clearsCache() {
        TEKCO_AnonymizationOrgConfigService.getConfig(); // populate
        TEKCO_AnonymizationOrgConfigService.resetCache();
        TEKCO_AnonymizationOrgConfigService.OrgConfig cfg = TEKCO_AnonymizationOrgConfigService.getConfig();
        System.assertNotEquals(null, cfg);
    }

    @isTest
    static void setConfigForTest_overridesResolvedConfig() {
        TEKCO_AnonymizationOrgConfigService.OrgConfig injected = tekcoModeConfig();
        injected.brandObjectApiName = 'ALH_Brand__c';
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(injected);

        System.assert(
            TEKCO_AnonymizationOrgConfigService.getConfig() === injected,
            'Injected config must be the one getConfig() returns'
        );
    }

    @isTest
    static void usesBrandObject_falseWhenBrandObjectApiNameBlank() {
        TEKCO_AnonymizationOrgConfigService.OrgConfig cfg = new TEKCO_AnonymizationOrgConfigService.OrgConfig();
        cfg.brandObjectApiName = null;
        System.assertEquals(false, cfg.usesBrandObject());
    }

    @isTest
    static void usesBrandObject_trueWhenBrandObjectApiNameSet() {
        TEKCO_AnonymizationOrgConfigService.OrgConfig cfg = new TEKCO_AnonymizationOrgConfigService.OrgConfig();
        cfg.brandObjectApiName = 'ALH_Brand__c';
        System.assertEquals(true, cfg.usesBrandObject());
    }

    @isTest
    static void hasObject_trueForExistingObject_falseForAbsentOne() {
        System.assertEquals(true, TEKCO_AnonymizationOrgConfigService.hasObject('Account'),
            'Account exists in every org');
        System.assertEquals(false, TEKCO_AnonymizationOrgConfigService.hasObject(UNKNOWN_OBJECT),
            'An absent object must be reported as missing, not throw');
        System.assertEquals(false, TEKCO_AnonymizationOrgConfigService.hasObject(null),
            'Blank object name must be handled');
    }

    @isTest
    static void getSObjectType_returnsTypeForExistingObject_nullForAbsentOne() {
        System.assertEquals(
            Account.SObjectType,
            TEKCO_AnonymizationOrgConfigService.getSObjectType('Account'),
            'Must return the SObjectType usable for newSObject()'
        );
        System.assertEquals(null, TEKCO_AnonymizationOrgConfigService.getSObjectType(UNKNOWN_OBJECT));
    }

    @isTest
    static void getFieldMap_nullForAbsentObject() {
        System.assertNotEquals(null, TEKCO_AnonymizationOrgConfigService.getFieldMap('Account'));
        System.assertEquals(null, TEKCO_AnonymizationOrgConfigService.getFieldMap(UNKNOWN_OBJECT));
    }

    @isTest
    static void hasField_falseWhenObjectAbsent() {
        System.assertEquals(true, TEKCO_AnonymizationOrgConfigService.hasField('Account', 'Name'));
        System.assertEquals(false, TEKCO_AnonymizationOrgConfigService.hasField(UNKNOWN_OBJECT, 'Name'),
            'A field on an absent object must be reported missing, not throw');
        System.assertEquals(false, TEKCO_AnonymizationOrgConfigService.hasField('Account', 'TEKCO_NoSuchField__c'));
    }

    private static void useExternalIdFields(String configured) {
        TEKCO_AnonymizationOrgConfigService.OrgConfig cfg = tekcoModeConfig();
        cfg.externalIdFields = configured;
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(cfg);
    }

    @isTest
    static void getExternalIdFieldsOn_keepsOnlyFieldsPresentOnTheObject() {
        useExternalIdFields('AccountNumber,TEKCO_NoSuchField__c');

        List<String> fields = TEKCO_AnonymizationOrgConfigService.getExternalIdFieldsOn('Account');

        System.assertEquals(1, fields.size(), 'Absent fields must be filtered out: ' + fields);
        System.assertEquals('AccountNumber', fields[0]);
    }

    @isTest
    static void getExternalIdFieldsOn_trimsWhitespaceAndSkipsEmptyEntries() {
        useExternalIdFields('  AccountNumber ,, Site  ');

        List<String> fields = TEKCO_AnonymizationOrgConfigService.getExternalIdFieldsOn('Account');

        System.assertEquals(new List<String>{ 'AccountNumber', 'Site' }, fields,
            'Entries must be trimmed and blanks dropped, declaration order preserved');
    }

    @isTest
    static void getExternalIdFieldsOn_returnsEmptyWhenNothingUsable() {
        useExternalIdFields(null);
        System.assertEquals(0,
            TEKCO_AnonymizationOrgConfigService.getExternalIdFieldsOn('Account').size(),
            'A blank setting yields no field');

        useExternalIdFields('AccountNumber');
        System.assertEquals(0,
            TEKCO_AnonymizationOrgConfigService.getExternalIdFieldsOn(UNKNOWN_OBJECT).size(),
            'An absent object yields no field rather than throwing');
    }

    @isTest
    static void buildBrandCondition_nullForEmptyBrandSelection() {
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(tekcoModeConfig());
        System.assertEquals(null,
            TEKCO_AnonymizationOrgConfigService.buildBrandCondition('Account', null));
        System.assertEquals(null,
            TEKCO_AnonymizationOrgConfigService.buildBrandCondition('Account', new List<String>()));
    }

    @isTest
    static void buildBrandCondition_brandObjectMode_probesFieldWithCForm() {
        TEKCO_AnonymizationOrgConfigService.OrgConfig cfg = tekcoModeConfig();
        cfg.brandObjectApiName       = 'ALH_Brand__c';
        cfg.brandCodeField           = 'Name';
        cfg.brandLookupFieldOnRecord = 'No_Such_Lookup__r';
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(cfg);

        System.assertEquals(null,
            TEKCO_AnonymizationOrgConfigService.buildBrandCondition('Account', new List<String>{ 'B1' }),
            'A lookup absent from the object must yield no condition, not a broken query');
    }

    @isTest
    static void buildBrandCondition_picklistMode_usesFieldWhenPresent() {
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(tekcoModeConfig());

        String condition = TEKCO_AnonymizationOrgConfigService.buildBrandCondition(
            'Account', new List<String>{ 'B1' }
        );

        Boolean hasBrandField =
            TEKCO_AnonymizationOrgConfigService.hasField('Account', 'TEKCO_Brand__c');
        Boolean hasCountryField =
            TEKCO_AnonymizationOrgConfigService.hasField('Account', 'TEKCO_Country__c');
        if (hasBrandField) {
            System.assertEquals('TEKCO_Brand__c IN (\'B1\')', condition);
        } else if (!hasCountryField) {
            System.assertEquals(null, condition,
                'No brand nor country field on Account in this org → no condition');
        }
    }

    @isTest
    static void brandOf_readsThePicklistOrFallsBackToNoBrand() {
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(tekcoModeConfig());

        System.assertEquals('BR_VIT',
            TEKCO_AnonymizationOrgConfigService.brandOf(new Account(TEKCO_Brand__c = 'BR_VIT')));
        System.assertEquals(TEKCO_AnonymizationOrgConfigService.NO_BRAND,
            TEKCO_AnonymizationOrgConfigService.brandOf(new Account()));
        System.assertEquals(TEKCO_AnonymizationOrgConfigService.NO_BRAND,
            TEKCO_AnonymizationOrgConfigService.brandOf(new AsyncApexJob()),
            'An object without brand field is numbered under (No brand)');
    }

    @isTest
    static void brandFieldPath_brandObjectModeNeedsTheLookup() {
        TEKCO_AnonymizationOrgConfigService.OrgConfig cfg = tekcoModeConfig();
        cfg.brandObjectApiName       = 'ALH_Brand__c';
        cfg.brandCodeField           = 'Name';
        cfg.brandLookupFieldOnRecord = 'No_Such_Lookup__r';
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(cfg);

        System.assertEquals(null, TEKCO_AnonymizationOrgConfigService.brandFieldPath('Account'));
        System.assertEquals(TEKCO_AnonymizationOrgConfigService.NO_BRAND,
            TEKCO_AnonymizationOrgConfigService.brandOf(new Account()));
    }

    @isTest
    static void brandFieldPath_brandObjectModeIgnoresAFieldThatIsNotALookupToTheBrandObject() {
        TEKCO_AnonymizationOrgConfigService.OrgConfig cfg = tekcoModeConfig();
        cfg.brandObjectApiName       = 'Account';
        cfg.brandCodeField           = 'Name';
        cfg.brandLookupFieldOnRecord = 'Name';
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(cfg);

        System.assertEquals(null, TEKCO_AnonymizationOrgConfigService.brandFieldPath('Account'),
            'A text field named like the lookup must not become a relationship path');
        System.assertEquals(null,
            TEKCO_AnonymizationOrgConfigService.buildBrandCondition('Account', new List<String>{ 'B1' }));
        System.assertEquals(TEKCO_AnonymizationOrgConfigService.NO_BRAND,
            TEKCO_AnonymizationOrgConfigService.brandOf(new Account(Name = 'B1')));

        cfg.brandLookupFieldOnRecord = 'ParentId';
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(cfg);
        System.assertEquals('ParentId.Name', TEKCO_AnonymizationOrgConfigService.brandFieldPath('Account'),
            'A lookup to the brand object keeps its path');

        cfg.brandObjectApiName = 'Contact';
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(cfg);
        System.assertEquals(null, TEKCO_AnonymizationOrgConfigService.brandFieldPath('Account'),
            'A lookup to another object is not the brand');
    }

    @isTest
    static void leadsTo_followsTheLookupPathToItsTarget() {
        System.assert(TEKCO_AnonymizationOrgConfigService.leadsTo('Contact', 'AccountId', 'Account'));
        System.assert(TEKCO_AnonymizationOrgConfigService.leadsTo('Contact', 'Account.ParentId', 'Account'));
        System.assert(!TEKCO_AnonymizationOrgConfigService.leadsTo('Contact', 'LastName', 'Account'),
            'A text field leads nowhere');
        System.assert(!TEKCO_AnonymizationOrgConfigService.leadsTo('Contact', 'Account.Name', 'Account'));
        System.assert(!TEKCO_AnonymizationOrgConfigService.leadsTo('Contact', 'AccountId', 'Case'),
            'A lookup to another object is not a path to the target');
        System.assert(!TEKCO_AnonymizationOrgConfigService.leadsTo('Contact', 'No_Such__c', 'Account'));
    }

    @isTest
    static void buildBrandCondition_nullWhenObjectCarriesNoBrandField() {
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(tekcoModeConfig());

        System.assertEquals(null,
            TEKCO_AnonymizationOrgConfigService.buildBrandCondition(
                'AsyncApexJob', new List<String>{ 'B1' }
            ),
            'An object with neither TEKCO_Brand__c nor TEKCO_Country__c must yield no condition');
    }

    @isTest
    static void toInClause_escapesQuotes() {
        System.assertEquals(
            '\'B1\', \'O\\\'Brien\'',
            TEKCO_AnonymizationOrgConfigService.toInClause(new List<String>{ 'B1', 'O\'Brien' }),
            'Values must be quoted, escaped and comma-joined'
        );
    }

    @isTest
    static void getCountriesForBrands_returnsEmptyForBlankInput() {
        System.assertEquals(0, TEKCO_AnonymizationOrgConfigService.getCountriesForBrands(null).size());
        System.assertEquals(0, TEKCO_AnonymizationOrgConfigService.getCountriesForBrands(new List<String>()).size());
    }

    @isTest
    static void getCountriesForBrands_brandObjectModeReturnsEmptyWhenFieldsUnset() {
        TEKCO_AnonymizationOrgConfigService.OrgConfig cfg = tekcoModeConfig();
        cfg.brandObjectApiName = 'ALH_Brand__c';
        cfg.brandCodeField     = null;   // incomplete config must not reach SOQL
        cfg.brandCountryField  = null;
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(cfg);

        System.assertEquals(
            0,
            TEKCO_AnonymizationOrgConfigService.getCountriesForBrands(new List<String>{ 'ANY' }).size(),
            'An incomplete brand-object config must yield no countries rather than fail'
        );
    }

    @isTest
    static void getCountriesForBrands_tekcoModeSurvivesAbsentMappingObject() {
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(tekcoModeConfig());

        List<String> countries = TEKCO_AnonymizationOrgConfigService.getCountriesForBrands(
            new List<String>{ 'TEKCO_NO_SUCH_BRAND' }
        );

        System.assertNotEquals(null, countries, 'Must never return null');
        System.assertEquals(0, countries.size(), 'A bogus brand maps to no country');
    }

    @isTest
    static void countryBrandConstants_matchTheObjectWhereItExists() {
        String mappingObject = TEKCO_AnonymizationOrgConfigService.COUNTRY_BRAND_OBJECT;
        if (!TEKCO_AnonymizationOrgConfigService.hasObject(mappingObject)) {
            return; // org does not own the mapping CMDT (e.g. Portugal) — nothing to check
        }
        System.assertEquals(true,
            TEKCO_AnonymizationOrgConfigService.hasField(
                mappingObject, TEKCO_AnonymizationOrgConfigService.COUNTRY_BRAND_BRAND_FIELD),
            'COUNTRY_BRAND_BRAND_FIELD no longer matches ' + mappingObject);
        System.assertEquals(true,
            TEKCO_AnonymizationOrgConfigService.hasField(
                mappingObject, TEKCO_AnonymizationOrgConfigService.COUNTRY_BRAND_COUNTRY_FIELD),
            'COUNTRY_BRAND_COUNTRY_FIELD no longer matches ' + mappingObject);
    }

    @isTest
    static void valueCondition_brandWithNoCountry_selectsNothing() {
        System.assertEquals(TEKCO_AnonymizationOrgConfigService.NO_RECORD_CONDITION,
            TEKCO_AnonymizationOrgConfigService.valueCondition('TEKCO_Country__c', 'TEKCO_Country__c', new List<String>(), false),
            'A brand with no country must not drop the brand filter');
        System.assertEquals('TEKCO_Country__c IN (\'FR\')',
            TEKCO_AnonymizationOrgConfigService.valueCondition('TEKCO_Country__c', 'TEKCO_Country__c', new List<String>{ 'FR' }, false));
    }

    @isTest
    static void valueCondition_noBrand_selectsTheBlankValues() {
        System.assertEquals('TEKCO_Brand__c = null',
            TEKCO_AnonymizationOrgConfigService.valueCondition('TEKCO_Brand__c', 'TEKCO_Brand__c', new List<String>(), true));
        System.assertEquals('(TEKCO_Brand__c IN (\'B1\') OR TEKCO_Brand__c = null)',
            TEKCO_AnonymizationOrgConfigService.valueCondition('TEKCO_Brand__c', 'TEKCO_Brand__c', new List<String>{ 'B1' }, true));
    }

    @isTest
    static void realBrands_dropsTheNoBrandOption() {
        System.assertEquals(new List<String>{ 'B1' }, TEKCO_AnonymizationOrgConfigService.realBrands(
            new List<String>{ TEKCO_AnonymizationOrgConfigService.NO_BRAND, 'B1' }
        ));
    }
}
