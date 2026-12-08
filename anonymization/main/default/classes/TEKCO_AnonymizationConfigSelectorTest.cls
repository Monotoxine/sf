/** Covers the input guards of the Custom Metadata selector. */
@isTest
private class TEKCO_AnonymizationConfigSelectorTest {

    @isTest
    static void toDevNames_extractsAndSkipsBlanks() {
        List<TEKCO_AnonymizationFieldConfig__mdt> configs = new List<TEKCO_AnonymizationFieldConfig__mdt>{
            new TEKCO_AnonymizationFieldConfig__mdt(DeveloperName = 'Cfg_A'),
            new TEKCO_AnonymizationFieldConfig__mdt(),                          // no DeveloperName
            new TEKCO_AnonymizationFieldConfig__mdt(DeveloperName = 'Cfg_B')
        };

        List<String> names = TEKCO_AnonymizationConfigSelector.toDevNames(configs);

        System.assertEquals(2, names.size(), 'Blank DeveloperName skipped');
        System.assert(names.contains('Cfg_A') && names.contains('Cfg_B'));
    }

    @isTest
    static void toDevNames_nullList_returnsEmpty() {
        System.assertEquals(0, TEKCO_AnonymizationConfigSelector.toDevNames(null).size());
    }

    @isTest
    static void loadFieldConfigsByDevNames_emptyInput_shortCircuits() {
        System.assertEquals(
            0,
            TEKCO_AnonymizationConfigSelector.loadFieldConfigsByDevNames(new List<String>()).size(),
            'Empty devName list returns empty without querying'
        );
        System.assertEquals(
            0,
            TEKCO_AnonymizationConfigSelector.loadFieldConfigsByDevNames(null).size(),
            'Null devName list returns empty'
        );
    }

    @isTest
    static void configKey_isTheDeveloperName() {
        TEKCO_AnonymizationFieldConfig__mdt config = new TEKCO_AnonymizationFieldConfig__mdt(
            DeveloperName                    = 'Patient_PersonEmail',
            TEKCO_ObjectApiName__c           = 'Account',
            TEKCO_FieldApiName__c            = 'PersonEmail',
            TEKCO_RecordTypeDeveloperName__c = 'Patient'
        );
        System.assertEquals('Patient_PersonEmail',
            TEKCO_AnonymizationConfigSelector.configKey(config),
            'La cle est le DeveloperName, pas une chaine composee');
    }

    @isTest
    static void configKey_twoConfigsOnTheSameFieldDoNotCollide() {
        TEKCO_AnonymizationFieldConfig__mdt individual = new TEKCO_AnonymizationFieldConfig__mdt(
            DeveloperName             = 'IndividualP_Address',
            TEKCO_ObjectApiName__c    = 'Address',
            TEKCO_FieldApiName__c     = 'Street',
            TEKCO_AdditionalFilter__c = 'X = 1'
        );
        TEKCO_AnonymizationFieldConfig__mdt patient = new TEKCO_AnonymizationFieldConfig__mdt(
            DeveloperName             = 'Patient_Address',
            TEKCO_ObjectApiName__c    = 'Address',
            TEKCO_FieldApiName__c     = 'Street',
            TEKCO_AdditionalFilter__c = 'X = 2'
        );

        System.assertNotEquals(
            TEKCO_AnonymizationConfigSelector.configKey(individual),
            TEKCO_AnonymizationConfigSelector.configKey(patient),
            'Deux configs sur le meme objet et le meme champ restent distinguables');
    }

    @isTest
    static void configKey_nullConfig_returnsEmpty() {
        System.assertEquals('', TEKCO_AnonymizationConfigSelector.configKey(null),
            'Aucune exception sur une config nulle');
    }

    @isTest
    static void recordTypesOf_singleValue_behavesAsBefore() {
        Set<String> recordTypes = TEKCO_AnonymizationConfigSelector.recordTypesOf(
            new TEKCO_AnonymizationFieldConfig__mdt(
                TEKCO_RecordTypeDeveloperName__c = 'ACCCO_Patient'
            )
        );

        System.assertEquals(1, recordTypes.size(), 'Un seul element');
        System.assert(recordTypes.contains('ACCCO_Patient'), 'La valeur d origine');
    }

    @isTest
    static void recordTypesOf_list_isSplit() {
        Set<String> recordTypes = TEKCO_AnonymizationConfigSelector.recordTypesOf(
            new TEKCO_AnonymizationFieldConfig__mdt(
                TEKCO_RecordTypeDeveloperName__c = 'ACCCO_IndividualPerson,ACCCO_Patient'
            )
        );

        System.assertEquals(2, recordTypes.size(), 'Les deux populations');
        System.assert(recordTypes.contains('ACCCO_IndividualPerson'));
        System.assert(recordTypes.contains('ACCCO_Patient'));
    }

    /** A list typed by hand in Setup carries spaces: they must not break anything. */
    @isTest
    static void recordTypesOf_toleratesSpacesAndEmptySegments() {
        Set<String> recordTypes = TEKCO_AnonymizationConfigSelector.recordTypesOf(
            new TEKCO_AnonymizationFieldConfig__mdt(
                TEKCO_RecordTypeDeveloperName__c = ' Patient ,, Prescriber , '
            )
        );

        System.assertEquals(2, recordTypes.size(), 'Segments vides ignores : ' + recordTypes);
        System.assert(recordTypes.contains('Patient') && recordTypes.contains('Prescriber'),
            'Valeurs detourees');
    }

    @isTest
    static void recordTypesOf_blankOrNull_returnsEmpty() {
        System.assertEquals(0, TEKCO_AnonymizationConfigSelector.recordTypesOf(
            new TEKCO_AnonymizationFieldConfig__mdt()).size());
        System.assertEquals(0, TEKCO_AnonymizationConfigSelector.recordTypesOf(
            new TEKCO_AnonymizationFieldConfig__mdt(
                TEKCO_RecordTypeDeveloperName__c = '   ')).size());
        System.assertEquals(0, TEKCO_AnonymizationConfigSelector.recordTypesOf(null).size());
    }

    @isTest
    static void isRecordTypeScoped_reflectsTheList() {
        System.assertEquals(false, TEKCO_AnonymizationConfigSelector.isRecordTypeScoped(
            new TEKCO_AnonymizationFieldConfig__mdt()),
            'Sans record type, la regle couvre tout l objet');
        System.assertEquals(true, TEKCO_AnonymizationConfigSelector.isRecordTypeScoped(
            new TEKCO_AnonymizationFieldConfig__mdt(
                TEKCO_RecordTypeDeveloperName__c = 'Patient,Prescriber')),
            'Avec une liste, elle est scopee');
    }

    @isTest
    static void filterByRecordTypes_keepsUnscopedAndMatchingRules() {
        TEKCO_AnonymizationFieldConfig__mdt unscoped = new TEKCO_AnonymizationFieldConfig__mdt(DeveloperName = 'Unscoped');
        TEKCO_AnonymizationFieldConfig__mdt patient  = new TEKCO_AnonymizationFieldConfig__mdt(
            DeveloperName = 'Patient', TEKCO_RecordTypeDeveloperName__c = 'ACCCO_Patient'
        );
        TEKCO_AnonymizationFieldConfig__mdt other    = new TEKCO_AnonymizationFieldConfig__mdt(
            DeveloperName = 'Other', TEKCO_RecordTypeDeveloperName__c = 'ACCCO_Hospital'
        );
        List<TEKCO_AnonymizationFieldConfig__mdt> configs =
            new List<TEKCO_AnonymizationFieldConfig__mdt>{ unscoped, patient, other };

        List<TEKCO_AnonymizationFieldConfig__mdt> kept =
            TEKCO_AnonymizationConfigSelector.filterByRecordTypes(configs, new List<String>{ 'ACCCO_Patient' });

        System.assertEquals(2, kept.size(), 'The Hospital rule is dropped');
        System.assertEquals('Unscoped', kept[0].DeveloperName);
        System.assertEquals('Patient', kept[1].DeveloperName);
        System.assertEquals(3,
            TEKCO_AnonymizationConfigSelector.filterByRecordTypes(configs, null).size(),
            'No selection keeps every rule');
    }

    @isTest
    static void withoutExcluded_dropsTheUntickedRules() {
        List<TEKCO_AnonymizationFieldConfig__mdt> configs = new List<TEKCO_AnonymizationFieldConfig__mdt>{
            new TEKCO_AnonymizationFieldConfig__mdt(DeveloperName = 'Cfg_A'),
            new TEKCO_AnonymizationFieldConfig__mdt(DeveloperName = 'Cfg_B')
        };

        List<TEKCO_AnonymizationFieldConfig__mdt> kept =
            TEKCO_AnonymizationConfigSelector.withoutExcluded(configs, new Set<String>{ 'Cfg_A' });

        System.assertEquals(1, kept.size());
        System.assertEquals('Cfg_B', kept[0].DeveloperName);
        System.assertEquals(2, TEKCO_AnonymizationConfigSelector.withoutExcluded(configs, null).size(),
            'No exclusion keeps every rule');
    }

    @isTest
    static void appliesToRecordType_followsTheRuleCoverage() {
        TEKCO_AnonymizationFieldConfig__mdt scoped = new TEKCO_AnonymizationFieldConfig__mdt(
            TEKCO_RecordTypeDeveloperName__c = 'Patient, Prescriber'
        );
        TEKCO_AnonymizationFieldConfig__mdt unscoped = new TEKCO_AnonymizationFieldConfig__mdt();

        System.assert(TEKCO_AnonymizationConfigSelector.appliesToRecordType(scoped, 'Prescriber'));
        System.assert(!TEKCO_AnonymizationConfigSelector.appliesToRecordType(scoped, 'Hospital'));
        System.assert(!TEKCO_AnonymizationConfigSelector.appliesToRecordType(scoped, null),
            'A record with no record type is outside a scoped rule');
        System.assert(TEKCO_AnonymizationConfigSelector.appliesToRecordType(unscoped, null));
        System.assert(TEKCO_AnonymizationConfigSelector.appliesToRecordType(unscoped, 'Hospital'));
    }

    @isTest
    static void emailMessagePatternOf_findsTheEmailRule() {
        System.assertEquals(null, TEKCO_AnonymizationConfigSelector.emailMessagePatternOf(null));
        System.assertEquals('EMAIL_MESSAGE_DELETE', TEKCO_AnonymizationConfigSelector.emailMessagePatternOf(
            new List<TEKCO_AnonymizationFieldConfig__mdt>{
                new TEKCO_AnonymizationFieldConfig__mdt(TEKCO_PatternType__c = 'LOREM_IPSUM'),
                new TEKCO_AnonymizationFieldConfig__mdt(TEKCO_PatternType__c = 'EMAIL_MESSAGE_DELETE')
            }
        ));
    }

    @isTest
    static void activeConfigs_onlyReturnsTheRequestedObjects() {
        List<String> configured = TEKCO_AnonymizationConfigSelector.configuredObjects();
        if (configured.isEmpty()) return;
        String objectApiName = configured[0];

        for (TEKCO_AnonymizationFieldConfig__mdt config
                : TEKCO_AnonymizationConfigSelector.activeConfigs(new List<String>{ objectApiName })) {
            System.assertEquals(objectApiName, config.TEKCO_ObjectApiName__c);
            System.assert(config.TEKCO_IsActive__c);
        }
        System.assert(TEKCO_AnonymizationConfigSelector.activeConfigs(null).size()
            >= TEKCO_AnonymizationConfigSelector.activeConfigs(new List<String>{ objectApiName }).size());
    }

    @isTest
    static void parentlessObjects_areConfiguredObjects() {
        Set<String> configured = new Set<String>(TEKCO_AnonymizationConfigSelector.configuredObjects());
        for (String objectApiName : TEKCO_AnonymizationConfigSelector.parentlessObjects()) {
            System.assert(configured.contains(objectApiName), objectApiName);
        }
    }

    @isTest
    static void configByDevName_nullForAnUnknownRule() {
        System.assertEquals(null, TEKCO_AnonymizationConfigSelector.configByDevName('No_Such_Rule_xyz'));
    }
}
