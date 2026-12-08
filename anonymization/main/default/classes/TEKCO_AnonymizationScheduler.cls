/**
 * @description Launches a By Criteria run on a schedule; the second constructor narrows its scope.
 */
public with sharing class TEKCO_AnonymizationScheduler implements Schedulable {

    private final List<String> recordTypes;
    private final List<String> objects;
    private final List<String> brands;

    public TEKCO_AnonymizationScheduler() {
        this(null, null, null);
    }

    public TEKCO_AnonymizationScheduler(
        List<String> recordTypes, List<String> objects, List<String> brands
    ) {
        this.recordTypes = recordTypes;
        this.objects     = objects;
        this.brands      = brands;
    }

    public void execute(SchedulableContext context) {
        try {
            TEKCO_AnonymizationBypassService.lockOrgWideRow();
        } catch (Exception e) {
            recordRefusal('another scheduled run held the lock (' + e.getMessage() + ')');
            return;
        }

        Savepoint beforeLaunch = Database.setSavepoint();
        try {
            TEKCO_AnonymizationGuard.assertCanAnonymize();
            TEKCO_AnonymizationLaunchService.launchByCriteria(brands, objects, null, recordTypes, null);
        } catch (Exception e) {
            Database.rollback(beforeLaunch);
            recordRefusal(e.getMessage());
        }
    }

    private void recordRefusal(String reason) {
        try {
            TEKCO_AnonymizationAuditService.recordRefused(
                TEKCO_AnonymizationLaunchService.labelFor(brands),
                TEKCO_AnonymizationLaunchService.labelFor(objects),
                'Scheduled run not started: ' + reason
            );
        } catch (Exception e) {
            System.debug(
                LoggingLevel.ERROR,
                'TEKCO_AnonymizationScheduler: run not started — ' + reason
                + ' (and the refusal could not be logged: ' + e.getMessage() + ')'
            );
        }
    }
}
