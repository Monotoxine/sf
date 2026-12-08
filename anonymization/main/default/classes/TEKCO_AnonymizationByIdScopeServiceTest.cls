@isTest
private class TEKCO_AnonymizationByIdScopeServiceTest {

    @isTest
    static void resolve_reportsValuesThatAreNotIds() {
        TEKCO_AnonymizationByIdScopeService.Scope scope = TEKCO_AnonymizationByIdScopeService.resolve(
            new List<String>{ 'not-an-id', '  ' }, null, null, null
        );

        System.assertEquals(1, scope.invalidIds.size(), 'Blank lines are ignored, nonsense is reported');
        System.assert(scope.invalidIds[0].contains('invalid ID'));
        System.assertEquals(0, scope.totalRecords());
    }

    @isTest
    static void resolve_keepsTheIdsOfConfiguredObjectsAndReportsTheOthers() {
        String configured = TEKCO_AnonymizationTestFactory.anyConfiguredObject();
        if (configured == null) return;
        Schema.SObjectType configuredType = TEKCO_AnonymizationOrgConfigService.getSObjectType(configured);
        String configuredId = configuredType.getDescribe().getKeyPrefix() + '000000000001AAA';
        String unconfiguredId = AsyncApexJob.SObjectType.getDescribe().getKeyPrefix() + '000000000001AAA';

        TEKCO_AnonymizationByIdScopeService.Scope scope = TEKCO_AnonymizationByIdScopeService.resolve(
            new List<String>{ configuredId, unconfiguredId }, null, null, null
        );

        System.assertEquals(1, scope.directIdsByObject.size());
        System.assert(scope.directIdsByObject.containsKey(configured));
        System.assertEquals(2, scope.parsedIdsByObject.size(), 'Both IDs are parsed');
        System.assertEquals(1, scope.invalidIds.size());
        System.assert(scope.invalidIds[0].contains('not configured'));
        System.assertEquals(1, scope.allIdsByObject().get(configured).size());
    }

    @isTest
    static void allIdsByObject_mergesDirectAndChildIds() {
        TEKCO_AnonymizationByIdScopeService.Scope scope = new TEKCO_AnonymizationByIdScopeService.Scope();
        Id first  = Id.valueOf(Contact.SObjectType.getDescribe().getKeyPrefix() + '000000000001AAA');
        Id second = Id.valueOf(Contact.SObjectType.getDescribe().getKeyPrefix() + '000000000002AAA');
        scope.directIdsByObject.put('Contact', new List<Id>{ first });
        scope.childIdsByObject.put('Contact', new List<Id>{ second });

        System.assertEquals(2, scope.allIdsByObject().get('Contact').size());
        System.assertEquals(2, scope.totalRecords());
        System.assertEquals(1, scope.directIdsByObject.get('Contact').size(), 'The direct list is not modified');
    }

    @isTest
    static void idsForPreview_returnsNothingForAnObjectOutsideTheScope() {
        System.assertEquals(0, TEKCO_AnonymizationByIdScopeService.idsForPreview(
            new List<String>{ 'not-an-id' }, null, null, null, 'Contact'
        ).size());
    }

    @isTest
    static void brandsOf_ignoresObjectsWithoutABrandField() {
        Id jobId = Id.valueOf(AsyncApexJob.SObjectType.getDescribe().getKeyPrefix() + '000000000001AAA');
        System.assertEquals(0, TEKCO_AnonymizationByIdScopeService.brandsOf(
            new Map<String, List<Id>>{ 'AsyncApexJob' => new List<Id>{ jobId } }
        ).size());
    }

    @isTest
    static void externalIdFields_emptyForABlankObject() {
        System.assertEquals(0, TEKCO_AnonymizationByIdScopeService.externalIdFields(null).size());
    }

}
