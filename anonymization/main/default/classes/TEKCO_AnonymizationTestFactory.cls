@isTest
public class TEKCO_AnonymizationTestFactory {

    public static TEKCO_AnonymizationAuditLog__c newLog() {
        TEKCO_AnonymizationAuditLog__c log = new TEKCO_AnonymizationAuditLog__c(
            TEKCO_TriggeredBy__c = UserInfo.getUserId(),
            TEKCO_BrandFilter__c = 'TEST',
            TEKCO_Status__c      = 'Running',
            TEKCO_StartTime__c   = Datetime.now()
        );
        insert log;
        return log;
    }

    public static TEKCO_AnonymizationRunContext contextFor(
        Id auditLogId, Integer accProcessed, Integer accFailed
    ) {
        TEKCO_AnonymizationRunContext ctx = new TEKCO_AnonymizationRunContext();
        ctx.auditLogId = auditLogId;
        ctx.byId       = false;
        ctx.addProcessed(accProcessed);
        ctx.addFailed(accFailed);
        return ctx;
    }

    public static String anyConfiguredObject() {
        for (TEKCO_AnonymizationFieldConfig__mdt config : TEKCO_AnonymizationConfigSelector.activeConfigs(null)) {
            if (String.isBlank(config.TEKCO_ObjectApiName__c)
                    || TEKCO_AnonymizationPatternService.isContentDocPattern(config.TEKCO_PatternType__c)) continue;
            if (TEKCO_AnonymizationOrgConfigService.hasObject(config.TEKCO_ObjectApiName__c)) {
                return config.TEKCO_ObjectApiName__c;
            }
        }
        return null;
    }

    public static void usePicklistBrandOrgConfig() {
        TEKCO_AnonymizationOrgConfigService.OrgConfig cfg = new TEKCO_AnonymizationOrgConfigService.OrgConfig();
        cfg.functionalIdField = 'TEKCO_FunctionalId__c';
        TEKCO_AnonymizationOrgConfigService.setConfigForTest(cfg);
    }
}
