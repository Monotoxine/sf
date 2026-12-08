@isTest
private class TEKCO_AnonymizationScopeQueryBuilderTest {

    private static TEKCO_AnonymizationFieldConfig__mdt config(
        String objectApiName, String fieldApiName, String patternType
    ) {
        return new TEKCO_AnonymizationFieldConfig__mdt(
            DeveloperName          = (objectApiName + '_' + fieldApiName).replaceAll('[^a-zA-Z0-9_]', '_'),
            TEKCO_ObjectApiName__c = objectApiName,
            TEKCO_FieldApiName__c  = fieldApiName,
            TEKCO_PatternType__c   = patternType,
            TEKCO_IsActive__c      = true
        );
    }

    /** Org-independent config: no brand object, no external ID field to add to the selection. */
    private static void useNeutralOrgConfig() {
        TEKCO_AnonymizationOrgConfigService.OrgConfig cfg =
            new TEKCO_AnonymizationOrgConfigService.OrgConfig();
        cfg.functionalIdField = 'TEKCO_FunctionalId__c';
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(cfg);
    }

    @isTest
    static void buildFieldSelection_keepsRealFieldsAndAlwaysSelectsId() {
        useNeutralOrgConfig();

        Test.startTest();
        TEKCO_AnonymizationScopeQueryBuilder.FieldSelection selection =
            TEKCO_AnonymizationScopeQueryBuilder.buildFieldSelection(
                'Account',
                new List<TEKCO_AnonymizationFieldConfig__mdt>{ config('Account', 'Phone', 'REGEX') },
                new Map<String, TEKCO_AnonymizationPattern__mdt>()
            );
        Test.stopTest();

        System.assert(selection.fields.contains('Id'), 'Id is always selected');
        System.assert(selection.fields.contains('Phone'), 'The configured field is selected');
        System.assertEquals(1, selection.validConfigs.size(), 'The config survives validation');
        System.assert(selection.errors.isEmpty(), 'A real field produces no error');
        System.assertEquals(false, selection.needsRecordTypeId, 'No record type declared');
    }

    @isTest
    static void buildFieldSelection_dropsFieldAbsentFromTheObject() {
        useNeutralOrgConfig();

        TEKCO_AnonymizationScopeQueryBuilder.FieldSelection selection =
            TEKCO_AnonymizationScopeQueryBuilder.buildFieldSelection(
                'Account',
                new List<TEKCO_AnonymizationFieldConfig__mdt>{
                    config('Account', 'ThisFieldDoesNotExist__c', 'REGEX')
                },
                new Map<String, TEKCO_AnonymizationPattern__mdt>()
            );

        System.assertEquals(0, selection.validConfigs.size(), 'The config is dropped');
        System.assertEquals(1, selection.errors.size(), 'The skip is reported');
        System.assert(selection.errors[0].contains('ThisFieldDoesNotExist__c'),
            'The error names the missing field');
        System.assertEquals(false, selection.fields.contains('ThisFieldDoesNotExist__c'),
            'A missing field must never reach the SELECT clause');
    }

    @isTest
    static void buildFieldSelection_skipsContentDocumentConfigs() {
        useNeutralOrgConfig();

        TEKCO_AnonymizationScopeQueryBuilder.FieldSelection selection =
            TEKCO_AnonymizationScopeQueryBuilder.buildFieldSelection(
                'Account',
                new List<TEKCO_AnonymizationFieldConfig__mdt>{
                    config('Account', null, 'DELETE_CONTENT_DOCUMENT'),
                    config('Account', 'Phone', 'REGEX')
                },
                new Map<String, TEKCO_AnonymizationPattern__mdt>()
            );

        System.assertEquals(1, selection.validConfigs.size(),
            'Only the field-level config is kept');
        System.assertEquals('REGEX', selection.validConfigs[0].TEKCO_PatternType__c,
            'The kept config is the REGEX one');
    }

    @isTest
    static void buildFieldSelection_requestsRecordTypeIdWhenAConfigIsRecordTypeScoped() {
        useNeutralOrgConfig();

        TEKCO_AnonymizationFieldConfig__mdt scoped = config('Account', 'Phone', 'REGEX');
        scoped.TEKCO_RecordTypeDeveloperName__c = 'Business';

        TEKCO_AnonymizationScopeQueryBuilder.FieldSelection selection =
            TEKCO_AnonymizationScopeQueryBuilder.buildFieldSelection(
                'Account',
                new List<TEKCO_AnonymizationFieldConfig__mdt>{ scoped },
                new Map<String, TEKCO_AnonymizationPattern__mdt>()
            );

        System.assertEquals(true, selection.needsRecordTypeId, 'A scoped config needs RecordTypeId');
        System.assert(selection.fields.contains('RecordTypeId'), 'RecordTypeId is selected');
    }

    @isTest
    static void buildFieldSelection_selectsStatusForEmailMessageLorem() {
        useNeutralOrgConfig();

        TEKCO_AnonymizationScopeQueryBuilder.FieldSelection selection =
            TEKCO_AnonymizationScopeQueryBuilder.buildFieldSelection(
                'EmailMessage',
                new List<TEKCO_AnonymizationFieldConfig__mdt>{
                    config('EmailMessage', 'TextBody', 'EMAIL_MESSAGE_LOREM')
                },
                new Map<String, TEKCO_AnonymizationPattern__mdt>()
            );

        System.assertNotEquals(null, TEKCO_AnonymizationConfigSelector.emailMessagePatternOf(selection.validConfigs), 'The lorem pattern is flagged');
        System.assert(selection.fields.contains('Status'),
            'Status decides mask-vs-delete, so it must be read');
    }

    @isTest
    static void buildFieldSelection_reportsUnknownObjectInsteadOfThrowing() {
        useNeutralOrgConfig();

        TEKCO_AnonymizationScopeQueryBuilder.FieldSelection selection =
            TEKCO_AnonymizationScopeQueryBuilder.buildFieldSelection(
                'ThisObjectDoesNotExist__c',
                new List<TEKCO_AnonymizationFieldConfig__mdt>(),
                new Map<String, TEKCO_AnonymizationPattern__mdt>()
            );

        System.assertEquals(1, selection.errors.size(), 'The missing object is reported');
        System.assertEquals(0, selection.validConfigs.size(), 'Nothing is kept');
    }

    @isTest
    static void selectClause_isSortedAndComplete() {
        String clause = TEKCO_AnonymizationScopeQueryBuilder.selectClause(
            new Set<String>{ 'Phone', 'Id', 'Name' }
        );
        System.assertEquals('SELECT Id, Name, Phone', clause,
            'Fields are sorted so the produced query is comparable');
    }

    @isTest
    static void whereClause_joinsOnlyNonBlankConditions() {
        System.assertEquals(
            '',
            TEKCO_AnonymizationScopeQueryBuilder.whereClause(new List<String>{ null, '', '  ' }),
            'No condition means no WHERE at all'
        );
        System.assertEquals(
            ' WHERE A = 1 AND B = 2',
            TEKCO_AnonymizationScopeQueryBuilder.whereClause(
                new List<String>{ 'A = 1', null, 'B = 2' }
            ),
            'Blank conditions are dropped, the rest are ANDed'
        );
    }

    /** Picklist-mode org (no brand object): brand scoping lands on TEKCO_Brand__c. */
    /** Brand-object org (Portugal shape): brand scoping traverses a lookup. */
    private static void useBrandObjectOrgConfig() {
        TEKCO_AnonymizationOrgConfigService.OrgConfig cfg =
            new TEKCO_AnonymizationOrgConfigService.OrgConfig();
        cfg.functionalIdField        = 'TEKCO_FunctionalId__c';
        cfg.brandObjectApiName       = 'ALH_Brand__c';
        cfg.brandCodeField           = 'ALH_Code__c';
        cfg.brandLookupFieldOnRecord = 'ALH_Brand__r';
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(cfg);
    }

    @isTest
    static void buildFieldSelection_ssnUniqueReadsTheBrand() {
        TEKCO_AnonymizationTestFactory.usePicklistBrandOrgConfig();

        TEKCO_AnonymizationScopeQueryBuilder.FieldSelection selection =
            TEKCO_AnonymizationScopeQueryBuilder.buildFieldSelection(
                'Account',
                new List<TEKCO_AnonymizationFieldConfig__mdt>{ config('Account', 'Phone', 'SSN_UNIQUE') },
                null
            );

        System.assert(selection.fields.contains('TEKCO_Brand__c'), 'The brand picks the numbering');
    }

    @isTest
    static void buildFieldScopeQuery_withoutBrandsHasNoWhereClause() {
        useNeutralOrgConfig();

        String soql = TEKCO_AnonymizationScopeQueryBuilder.buildFieldScopeQuery(
            'Account', new Set<String>{ 'Id', 'Phone' }, new List<String>(), null, null, null
        );

        System.assertEquals('SELECT Id, Phone FROM Account', soql,
            'No brand and no additional filter means no WHERE at all');
    }

    @isTest
    static void buildFieldScopeQuery_appendsTheAdditionalFilter() {
        useNeutralOrgConfig();

        String soql = TEKCO_AnonymizationScopeQueryBuilder.buildFieldScopeQuery(
            'Account', new Set<String>{ 'Id' }, null, null, null, 'IsDeleted = false'
        );

        System.assertEquals('SELECT Id FROM Account WHERE IsDeleted = false', soql,
            'The per-object additional filter is applied on its own');
    }

    @isTest
    static void buildFieldScopeQuery_dropsBrandScopeWhenTheObjectCannotCarryIt() {
        useBrandObjectOrgConfig();   // Account has no ALH_Brand__c lookup in this org

        String soql = TEKCO_AnonymizationScopeQueryBuilder.buildFieldScopeQuery(
            'Account', new Set<String>{ 'Id' }, new List<String>{ 'BRAND_A' }, null, null, null
        );

        System.assertEquals('SELECT Id FROM Account', soql,
            'An impossible brand condition is dropped, never guessed');
    }

    @isTest
    static void buildFieldScopeQuery_emailMessageFallsBackToTheParentCaseWhenAvailable() {
        TEKCO_AnonymizationTestFactory.usePicklistBrandOrgConfig();

        String soql = TEKCO_AnonymizationScopeQueryBuilder.buildFieldScopeQuery(
            'EmailMessage', new Set<String>{ 'Id' }, new List<String>{ 'BRAND_A' }, null,
            new List<TEKCO_AnonymizationFieldConfig__mdt>{ config('EmailMessage', 'TextBody', 'EMAIL_MESSAGE_LOREM') }, null
        );

        Boolean caseHasBrand =
            TEKCO_AnonymizationOrgConfigService.hasField('Case', 'TEKCO_Brand__c');
        Boolean emailHasBrand =
            TEKCO_AnonymizationOrgConfigService.hasField('EmailMessage', 'TEKCO_Brand__c');

        if (!emailHasBrand && caseHasBrand) {
            System.assert(soql.contains('Parent.TEKCO_Brand__c IN (\'BRAND_A\')'),
                'The parent Case carries the brand scope');
        } else {
            System.assertEquals(false, soql.contains('Parent.TEKCO_Brand__c'),
                'Without the field on Case, no parent traversal is emitted');
        }
    }

    @isTest
    static void buildByIdScopeQuery_bindsTheNamedIdCollection() {
        String soql = TEKCO_AnonymizationScopeQueryBuilder.buildByIdScopeQuery(
            'Contact', new Set<String>{ 'Id', 'Email' }, 'recordIds'
        );

        System.assertEquals('SELECT Email, Id FROM Contact WHERE Id IN :recordIds', soql,
            'The bind name reaches the query so the batch field resolves it');
    }

    @isTest
    static void buildContentDocScopeQuery_escapesTheRecordTypeName() {
        useNeutralOrgConfig();

        String soql = TEKCO_AnonymizationScopeQueryBuilder.buildContentDocScopeQuery(
            'Account', null, null, cdRules('O\'Brien'), null
        );

        System.assert(soql.contains('RecordType.DeveloperName IN (\'O\\\'Brien\')'),
            'A quote in a record type name is escaped, not injected: ' + soql);
    }

    /** A single-valued rule produces exactly one value in the IN. */
    @isTest
    static void buildContentDocScopeQuery_oneRecordType_behavesAsBefore() {
        useNeutralOrgConfig();

        String soql = TEKCO_AnonymizationScopeQueryBuilder.buildContentDocScopeQuery(
            'Account', null, null, cdRules('Patient'), null
        );

        System.assertEquals(
            'SELECT Id FROM Account WHERE RecordType.DeveloperName IN (\'Patient\')',
            soql,
            'Meme perimetre qu avec l ancienne egalite');
    }

    @isTest
    static void buildContentDocScopeQuery_severalRecordTypes_areAllIncluded() {
        useNeutralOrgConfig();

        String soql = TEKCO_AnonymizationScopeQueryBuilder.buildContentDocScopeQuery(
            'Account', null, null, cdRules('Prescriber,Patient'), null
        );

        System.assertEquals(
            'SELECT Id FROM Account WHERE RecordType.DeveloperName IN (\'Patient\', \'Prescriber\')',
            soql,
            'Les deux populations, triees pour que la requete soit comparable');
    }

    @isTest
    static void buildContentDocScopeQuery_withNothingToFilterSelectsTheWholeObject() {
        useNeutralOrgConfig();

        System.assertEquals(
            'SELECT Id FROM Account',
            TEKCO_AnonymizationScopeQueryBuilder.buildContentDocScopeQuery('Account', null, null, null, null),
            'No brand, no record type, no filter'
        );
    }

    private static TEKCO_AnonymizationFieldConfig__mdt withFilter(String filter) {
        return new TEKCO_AnonymizationFieldConfig__mdt(
            TEKCO_ObjectApiName__c    = 'Address',
            TEKCO_FieldApiName__c     = 'Street',
            TEKCO_AdditionalFilter__c = filter
        );
    }

    @isTest
    static void combineAdditionalFilters_twoFilters_areBothApplied() {
        String filter = TEKCO_AnonymizationScopeQueryBuilder.combineAdditionalFilters(
            new List<TEKCO_AnonymizationFieldConfig__mdt>{
                withFilter('A = 1'), withFilter('B = 2')
            }
        );

        System.assertEquals('((A = 1) OR (B = 2))', filter,
            'Les deux termes, tries, englobes');
    }

    @isTest
    static void combineAdditionalFilters_singleFilter_isParenthesisedToo() {
        System.assertEquals(
            '((X = 1 OR Y = 2))',
            TEKCO_AnonymizationScopeQueryBuilder.combineAdditionalFilters(
                new List<TEKCO_AnonymizationFieldConfig__mdt>{ withFilter('X = 1 OR Y = 2') }
            ),
            'Un filtre unique est englobe : il peut contenir son propre OR');
    }

    @isTest
    static void combineAdditionalFilters_anUnfilteredRuleLiftsTheRestriction() {
        System.assertEquals(null,
            TEKCO_AnonymizationScopeQueryBuilder.combineAdditionalFilters(
                new List<TEKCO_AnonymizationFieldConfig__mdt>{
                    withFilter('A = 1'), withFilter(null)
                }
            ),
            'Aucun filtre : l objet est lu en entier');
    }

    /** Unticking a rule removes its term from the OR. */
    @isTest
    static void combineAdditionalFilters_droppingARuleNarrows() {
        String both = TEKCO_AnonymizationScopeQueryBuilder.combineAdditionalFilters(
            new List<TEKCO_AnonymizationFieldConfig__mdt>{ withFilter('A = 1'), withFilter('B = 2') }
        );
        String one = TEKCO_AnonymizationScopeQueryBuilder.combineAdditionalFilters(
            new List<TEKCO_AnonymizationFieldConfig__mdt>{ withFilter('A = 1') }
        );

        System.assertNotEquals(both, one, 'Retirer une regle change la requete');
        System.assert(!one.contains('B = 2'), 'Le terme de la regle decochee a disparu : ' + one);
    }

    @isTest
    static void combineAdditionalFilters_nothing_returnsNull() {
        System.assertEquals(null,
            TEKCO_AnonymizationScopeQueryBuilder.combineAdditionalFilters(null));
        System.assertEquals(null,
            TEKCO_AnonymizationScopeQueryBuilder.combineAdditionalFilters(
                new List<TEKCO_AnonymizationFieldConfig__mdt>()));
    }

    @isTest
    static void buildHistoryScopeQuery_targetsTheConfiguredFieldsOnTheScopedParents() {
        useNeutralOrgConfig();

        String soql = TEKCO_AnonymizationScopeQueryBuilder.buildHistoryScopeQuery(
            'Account', 'AccountHistory', 'AccountId',
            new Set<String>{ 'Phone', 'Name' }, null, null, null, 'IsDeleted = false'
        );

        System.assertEquals(
            'SELECT Id, Field, AccountId FROM AccountHistory WHERE Field IN (\'Name\', \'Phone\')'
            + ' AND AccountId IN (SELECT Id FROM Account WHERE IsDeleted = false)',
            soql,
            'History rows are targeted by field and scoped through the parent query'
        );
    }

    @isTest
    static void buildHistoryScopeQuery_withoutFieldsReturnsNull() {
        useNeutralOrgConfig();

        System.assertEquals(null,
            TEKCO_AnonymizationScopeQueryBuilder.buildHistoryScopeQuery(
                'Account', 'AccountHistory', 'AccountId', new Set<String>(), null, null, null, null
            ),
            'No targeted field means no query at all');

        System.assertEquals(null,
            TEKCO_AnonymizationScopeQueryBuilder.buildHistoryByIdScopeQuery(
                'AccountHistory', 'AccountId', null, 'recordIds'
            ),
            'Same contract on the By ID side');
    }

    @isTest
    static void buildHistoryByIdScopeQuery_bindsTheParentIds() {
        String soql = TEKCO_AnonymizationScopeQueryBuilder.buildHistoryByIdScopeQuery(
            'AccountHistory', 'AccountId', new Set<String>{ 'Phone' }, 'recordIds'
        );

        System.assertEquals(
            'SELECT Id, Field, AccountId FROM AccountHistory WHERE Field IN (\'Phone\') AND AccountId IN :recordIds',
            soql,
            'The By ID history scope is the same shape without the parent subquery'
        );
    }

    @isTest
    static void computeHistoryObjectName_customObject() {
        String result = TEKCO_AnonymizationScopeQueryBuilder.historyObjectNameFor('MyObj__c');
        System.assertEquals('MyObj__History', result, 'Custom object history suffix');
    }

    @isTest
    static void computeHistoryObjectName_standardObject() {
        String result = TEKCO_AnonymizationScopeQueryBuilder.historyObjectNameFor('Account');
        System.assertEquals('AccountHistory', result, 'Standard object history suffix');
    }

    @isTest
    static void computeParentIdFieldName_customObject() {
        System.assertEquals('ParentId', TEKCO_AnonymizationScopeQueryBuilder.historyParentIdFieldFor('MyObj__c'));
    }

    @isTest
    static void computeParentIdFieldName_standardObject() {
        System.assertEquals('AccountId', TEKCO_AnonymizationScopeQueryBuilder.historyParentIdFieldFor('Account'));
    }

    private static List<TEKCO_AnonymizationFieldConfig__mdt> accountConfigs(String recordTypes) {
        return new List<TEKCO_AnonymizationFieldConfig__mdt>{
            new TEKCO_AnonymizationFieldConfig__mdt(
                TEKCO_ObjectApiName__c           = 'Account',
                TEKCO_FieldApiName__c            = 'Phone',
                TEKCO_RecordTypeDeveloperName__c = recordTypes
            )
        };
    }

    /** With no selection, only the rules' record types are read. */
    @isTest
    static void recordTypeCondition_noSelection_readsOnlyTheRecordTypesTheRulesCover() {
        useNeutralOrgConfig();

        List<TEKCO_AnonymizationFieldConfig__mdt> configs = accountConfigs('ACCCO_Patient');
        configs.addAll(accountConfigs('ACCCO_IndividualPerson'));

        String expected = 'RecordType.DeveloperName IN (\'ACCCO_IndividualPerson\', \'ACCCO_Patient\')';
        System.assertEquals(expected,
            TEKCO_AnonymizationScopeQueryBuilder.recordTypeCondition('Account', null, configs));
        System.assertEquals(expected,
            TEKCO_AnonymizationScopeQueryBuilder.recordTypeCondition('Account', new List<String>(), configs));
    }

    /** A rule with no record type keeps the whole object. */
    @isTest
    static void recordTypeCondition_noSelection_oneUnscopedRuleKeepsTheWholeObject() {
        useNeutralOrgConfig();

        List<TEKCO_AnonymizationFieldConfig__mdt> configs = accountConfigs('ACCCO_Patient');
        configs.addAll(accountConfigs(null));

        System.assertEquals(null,
            TEKCO_AnonymizationScopeQueryBuilder.recordTypeCondition('Account', null, configs));
    }

    /** Object with no record type: no condition. */
    @isTest
    static void recordTypeCondition_noSelection_objectWithoutRecordTypes_addsNothing() {
        useNeutralOrgConfig();

        System.assertEquals(null, TEKCO_AnonymizationScopeQueryBuilder.recordTypeCondition(
            'Pricebook2', null, new List<TEKCO_AnonymizationFieldConfig__mdt>{
                new TEKCO_AnonymizationFieldConfig__mdt(
                    TEKCO_ObjectApiName__c = 'Pricebook2', TEKCO_FieldApiName__c = 'Description',
                    TEKCO_RecordTypeDeveloperName__c = 'Anything')
            }));
    }

    @isTest
    static void recordTypeCondition_narrowsARuleCoveringSeveralPopulations() {
        useNeutralOrgConfig();

        String condition = TEKCO_AnonymizationScopeQueryBuilder.recordTypeCondition(
            'Account',
            new List<String>{ 'ACCCO_Patient' },
            accountConfigs('ACCCO_IndividualPerson,ACCCO_Patient')
        );

        System.assertEquals('RecordType.DeveloperName IN (\'ACCCO_Patient\')', condition,
            'Seule la population selectionnee est lue : ' + condition);
    }

    /** A record type declared by another object must not filter this one. */
    @isTest
    static void recordTypeCondition_ignoresRecordTypesTheObjectDoesNotDeclare() {
        useNeutralOrgConfig();

        System.assertEquals('RecordType.DeveloperName IN (\'ACCCO_Patient\')',
            TEKCO_AnonymizationScopeQueryBuilder.recordTypeCondition(
                'Account',
                new List<String>{ 'CTCCO_StandardContact' },
                accountConfigs('ACCCO_Patient')),
            'A Contact record type does not filter an Account query: the rules keep their own record types');
    }

    @isTest
    static void recordTypeCondition_severalSelected_areSortedAndEscaped() {
        useNeutralOrgConfig();

        System.assertEquals(
            'RecordType.DeveloperName IN (\'ACCCO_IndividualPerson\', \'ACCCO_Patient\')',
            TEKCO_AnonymizationScopeQueryBuilder.recordTypeCondition(
                'Account',
                new List<String>{ 'ACCCO_Patient', 'ACCCO_IndividualPerson' },
                accountConfigs('ACCCO_IndividualPerson,ACCCO_Patient')),
            'Triees, pour que la requete soit comparable d un run a l autre');
    }

    @isTest
    static void recordTypeCondition_withoutConfigs_addsNothing() {
        useNeutralOrgConfig();

        System.assertEquals(null, TEKCO_AnonymizationScopeQueryBuilder.recordTypeCondition(
            'Account', new List<String>{ 'ACCCO_Patient' }, null));
        System.assertEquals(null, TEKCO_AnonymizationScopeQueryBuilder.recordTypeCondition(
            'Account', new List<String>{ 'ACCCO_Patient' },
            new List<TEKCO_AnonymizationFieldConfig__mdt>()));
    }

    /** The condition reaches the field-phase query. */
    @isTest
    static void buildFieldScopeQuery_appliesTheRecordTypeSelection() {
        useNeutralOrgConfig();

        String soql = TEKCO_AnonymizationScopeQueryBuilder.buildFieldScopeQuery(
            'Account', new Set<String>{ 'Id' }, null,
            new List<String>{ 'ACCCO_Patient' },
            accountConfigs('ACCCO_IndividualPerson,ACCCO_Patient'),
            null
        );

        System.assertEquals(
            'SELECT Id FROM Account WHERE RecordType.DeveloperName IN (\'ACCCO_Patient\')',
            soql,
            'La phase champ ne lit que la population selectionnee : ' + soql);
    }

    /** And the history-phase query, through the subquery on the parent. */
    @isTest
    static void buildHistoryScopeQuery_appliesTheRecordTypeSelection() {
        useNeutralOrgConfig();

        String soql = TEKCO_AnonymizationScopeQueryBuilder.buildHistoryScopeQuery(
            'Account', 'AccountHistory', 'AccountId', new Set<String>{ 'Phone' }, null,
            new List<String>{ 'ACCCO_Patient' },
            accountConfigs('ACCCO_IndividualPerson,ACCCO_Patient'),
            null
        );

        System.assert(soql.contains('RecordType.DeveloperName IN (\'ACCCO_Patient\')'),
            'Les lignes d historique suivent le meme perimetre : ' + soql);
    }

    /** The file phase intersects the rule's coverage with the selection. */
    @isTest
    static void buildContentDocScopeQuery_intersectsRuleCoverageWithTheSelection() {
        useNeutralOrgConfig();

        String soql = TEKCO_AnonymizationScopeQueryBuilder.buildContentDocScopeQuery(
            'Account', null,
            new List<String>{ 'ACCCO_Patient' },
            cdRules('ACCCO_IndividualPerson,ACCCO_Patient'),
            null
        );

        System.assertEquals(
            'SELECT Id FROM Account WHERE RecordType.DeveloperName IN (\'ACCCO_Patient\')',
            soql,
            'Les fichiers de la population non selectionnee ne sont pas supprimes : ' + soql);
    }

    /** Rule with no record type, narrowed run: the selection still bounds the query. */
    @isTest
    static void buildContentDocScopeQuery_unscopedRuleIsStillBoundedByTheSelection() {
        useNeutralOrgConfig();

        String soql = TEKCO_AnonymizationScopeQueryBuilder.buildContentDocScopeQuery(
            'Account', null,
            new List<String>{ 'ACCCO_Patient' },
            cdRules(null),
            null
        );

        System.assertEquals(
            'SELECT Id FROM Account WHERE RecordType.DeveloperName IN (\'ACCCO_Patient\')',
            soql,
            'Une regle couvrant tout l objet reste bornee par la selection : ' + soql);
    }

    /** A record type absent from the object does not filter its query. */
    @isTest
    static void buildContentDocScopeQuery_ignoresSelectedRecordTypesTheObjectDoesNotHave() {
        useNeutralOrgConfig();

        String soql = TEKCO_AnonymizationScopeQueryBuilder.buildContentDocScopeQuery(
            'Account', null,
            new List<String>{ 'NoSuchRecordType_xyz' },
            cdRules(null),
            null
        );

        System.assertEquals('SELECT Id FROM Account', soql,
            'Un record type absent de l objet ne filtre pas : ' + soql);
    }

    @isTest
    static void buildFieldSelection_emailMessageDelete_isFlaggedWithoutStatus() {
        TEKCO_AnonymizationScopeQueryBuilder.FieldSelection selection =
            TEKCO_AnonymizationScopeQueryBuilder.buildFieldSelection(
                'EmailMessage',
                new List<TEKCO_AnonymizationFieldConfig__mdt>{
                    config('EmailMessage', 'TextBody', 'EMAIL_MESSAGE_DELETE')
                },
                null
            );
        System.assertNotEquals(null, TEKCO_AnonymizationConfigSelector.emailMessagePatternOf(selection.validConfigs), 'The Case brand fallback applies');
        System.assertEquals(false, selection.fields.contains('Status'), 'Status is only read to tell drafts apart');
        System.assertEquals('EMAIL_MESSAGE_DELETE',
            TEKCO_AnonymizationConfigSelector.emailMessagePatternOf(selection.validConfigs));
    }
    private static List<TEKCO_AnonymizationFieldConfig__mdt> cdRules(String recordTypes) {
        return new List<TEKCO_AnonymizationFieldConfig__mdt>{
            new TEKCO_AnonymizationFieldConfig__mdt(
                TEKCO_ObjectApiName__c           = 'Account',
                TEKCO_PatternType__c             = 'DELETE_CONTENT_DOCUMENT',
                TEKCO_RecordTypeDeveloperName__c = recordTypes
            )
        };
    }

    @isTest
    static void brandCondition_nullForEmptyBrandSelection() {
        TEKCO_AnonymizationTestFactory.usePicklistBrandOrgConfig();
        System.assertEquals(null,
            TEKCO_AnonymizationScopeQueryBuilder.brandCondition('Account', null, null));
        System.assertEquals(null,
            TEKCO_AnonymizationScopeQueryBuilder.brandCondition('Account', new List<String>(), null));
    }

    @isTest
    static void brandCondition_brandObjectMode_probesFieldWithCForm() {
        TEKCO_AnonymizationOrgConfigService.OrgConfig cfg = new TEKCO_AnonymizationOrgConfigService.OrgConfig();
        cfg.brandObjectApiName       = 'ALH_Brand__c';
        cfg.brandCodeField           = 'Name';
        cfg.brandLookupFieldOnRecord = 'No_Such_Lookup__r';
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(cfg);

        System.assertEquals(null,
            TEKCO_AnonymizationScopeQueryBuilder.brandCondition('Account', new List<String>{ 'B1' }, null),
            'A lookup absent from the object must yield no condition, not a broken query');
    }

    @isTest
    static void brandCondition_picklistMode_usesFieldWhenPresent() {
        TEKCO_AnonymizationTestFactory.usePicklistBrandOrgConfig();

        String condition = TEKCO_AnonymizationScopeQueryBuilder.brandCondition(
            'Account', new List<String>{ 'B1' }, null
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
    static void brandCondition_nullWhenObjectCarriesNoBrandField() {
        TEKCO_AnonymizationTestFactory.usePicklistBrandOrgConfig();

        System.assertEquals(null,
            TEKCO_AnonymizationScopeQueryBuilder.brandCondition(
                'AsyncApexJob', new List<String>{ 'B1' }, null
            ),
            'An object with neither TEKCO_Brand__c nor TEKCO_Country__c must yield no condition');
    }

    @isTest
    static void toInClause_escapesQuotes() {
        System.assertEquals(
            '\'B1\', \'O\\\'Brien\'',
            TEKCO_AnonymizationScopeQueryBuilder.toInClause(new List<String>{ 'B1', 'O\'Brien' }),
            'Values must be quoted, escaped and comma-joined'
        );
    }

    @isTest
    static void valueCondition_brandWithNoCountry_selectsNothing() {
        System.assertEquals(TEKCO_AnonymizationScopeQueryBuilder.NO_RECORD_CONDITION,
            TEKCO_AnonymizationScopeQueryBuilder.valueCondition('TEKCO_Country__c', 'TEKCO_Country__c', new List<String>(), false),
            'A brand with no country must not drop the brand filter');
        System.assertEquals('TEKCO_Country__c IN (\'FR\')',
            TEKCO_AnonymizationScopeQueryBuilder.valueCondition('TEKCO_Country__c', 'TEKCO_Country__c', new List<String>{ 'FR' }, false));
    }

    @isTest
    static void valueCondition_noBrand_selectsTheBlankValues() {
        System.assertEquals('TEKCO_Brand__c = null',
            TEKCO_AnonymizationScopeQueryBuilder.valueCondition('TEKCO_Brand__c', 'TEKCO_Brand__c', new List<String>(), true));
        System.assertEquals('(TEKCO_Brand__c IN (\'B1\') OR TEKCO_Brand__c = null)',
            TEKCO_AnonymizationScopeQueryBuilder.valueCondition('TEKCO_Brand__c', 'TEKCO_Brand__c', new List<String>{ 'B1' }, true));
    }


    @isTest
    static void recordTypeCondition_unscopedRuleKeepsEverySelectedRecordType() {
        useNeutralOrgConfig();
        List<String> onAccount = new List<String>(TEKCO_AnonymizationOrgConfigService.recordTypeDevNames('Account'));
        onAccount.sort();
        if (onAccount.size() < 2) return;
        String scopedType = onAccount[0];
        String otherType  = onAccount[1];

        String condition = TEKCO_AnonymizationScopeQueryBuilder.recordTypeCondition(
            'Account',
            new List<String>{ scopedType, otherType },
            new List<TEKCO_AnonymizationFieldConfig__mdt>{
                new TEKCO_AnonymizationFieldConfig__mdt(TEKCO_RecordTypeDeveloperName__c = scopedType),
                new TEKCO_AnonymizationFieldConfig__mdt()
            }
        );

        System.assert(condition.contains('\'' + scopedType + '\''), condition);
        System.assert(condition.contains('\'' + otherType + '\''),
            'The unscoped rule covers the other selected record type too: ' + condition);
    }

    @isTest
    static void buildCountQuery_usesTheFiltersOfTheRulesItIsGiven() {
        useNeutralOrgConfig();
        List<TEKCO_AnonymizationFieldConfig__mdt> bothRules = new List<TEKCO_AnonymizationFieldConfig__mdt>{
            withFilter('Name = \'A\''), withFilter('Name = \'B\'')
        };

        String both = TEKCO_AnonymizationScopeQueryBuilder.buildCountQuery('Contact', null, null, bothRules);
        String one  = TEKCO_AnonymizationScopeQueryBuilder.buildCountQuery(
            'Contact', null, null, new List<TEKCO_AnonymizationFieldConfig__mdt>{ bothRules[0] }
        );

        System.assert(both.startsWith('SELECT COUNT() FROM Contact WHERE '), both);
        System.assert(both.contains('Name = \'B\''), both);
        System.assert(!one.contains('Name = \'B\''),
            'An unticked rule no longer widens the count: ' + one);
    }


    @isTest
    static void brandFilter_nullWithoutABrandSelection() {
        useNeutralOrgConfig();
        System.assertEquals(null, TEKCO_AnonymizationScopeQueryBuilder.brandFilter('Account', null, null));
    }

    @isTest
    static void brandFilter_saysAnObjectWithNeitherBrandNorCountryIsNotFiltered() {
        useNeutralOrgConfig();
        TEKCO_AnonymizationScopeQueryBuilder.BrandFilter filter =
            TEKCO_AnonymizationScopeQueryBuilder.brandFilter('AsyncApexJob', new List<String>{ 'B1' }, null);
        System.assertEquals(TEKCO_AnonymizationScopeQueryBuilder.NOT_FILTERED, filter.kind);
        System.assertEquals(null, filter.condition);
    }

    @isTest
    static void brandFilter_usesTheBrandFieldFirst() {
        TEKCO_AnonymizationTestFactory.usePicklistBrandOrgConfig();
        if (!TEKCO_AnonymizationOrgConfigService.hasField('Account', 'TEKCO_Brand__c')) return;
        TEKCO_AnonymizationScopeQueryBuilder.BrandFilter filter =
            TEKCO_AnonymizationScopeQueryBuilder.brandFilter('Account', new List<String>{ 'B1' }, null);
        System.assertEquals(TEKCO_AnonymizationScopeQueryBuilder.FILTERED_BY_BRAND, filter.kind);
        System.assertEquals('TEKCO_Brand__c IN (\'B1\')', filter.condition);
    }

    @isTest
    static void brandFilter_fallsBackOnTheConfiguredRecordCountryField() {
        if (TEKCO_AnonymizationOrgConfigService.hasField('Lead', 'TEKCO_Brand__c')) return;
        TEKCO_AnonymizationOrgConfigService.OrgConfig cfg = new TEKCO_AnonymizationOrgConfigService.OrgConfig();
        cfg.recordCountryField = 'Country';
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(cfg);

        TEKCO_AnonymizationScopeQueryBuilder.BrandFilter filter =
            TEKCO_AnonymizationScopeQueryBuilder.brandFilter('Lead', new List<String>{ 'NO_SUCH_BRAND' }, null);
        System.assertEquals(TEKCO_AnonymizationScopeQueryBuilder.FILTERED_BY_COUNTRY, filter.kind);
        System.assertEquals(TEKCO_AnonymizationScopeQueryBuilder.NO_RECORD_CONDITION, filter.condition,
            'A brand with no country selects nothing on the configured country field');

        cfg.recordCountryField = null;
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(cfg);
        System.assertEquals(TEKCO_AnonymizationScopeQueryBuilder.NOT_FILTERED,
            TEKCO_AnonymizationScopeQueryBuilder.brandFilter('Lead', new List<String>{ 'NO_SUCH_BRAND' }, null).kind,
            'No country field configured: no brand filter');
    }

    @isTest
    static void brandFilter_emailMessageFallsBackOnItsCaseBrand() {
        TEKCO_AnonymizationTestFactory.usePicklistBrandOrgConfig();
        if (!TEKCO_AnonymizationOrgConfigService.hasField('Case', 'TEKCO_Brand__c')) return;
        TEKCO_AnonymizationScopeQueryBuilder.BrandFilter filter = TEKCO_AnonymizationScopeQueryBuilder.brandFilter(
            'EmailMessage', new List<String>{ 'B1' },
            new List<TEKCO_AnonymizationFieldConfig__mdt>{ config('EmailMessage', 'TextBody', 'EMAIL_MESSAGE_DELETE') }
        );
        System.assertEquals(TEKCO_AnonymizationScopeQueryBuilder.FILTERED_BY_CASE_BRAND, filter.kind);
        System.assertEquals('Parent.TEKCO_Brand__c IN (\'B1\')', filter.condition);
    }
}
