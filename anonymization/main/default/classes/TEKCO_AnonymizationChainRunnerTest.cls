/** Covers TEKCO_AnonymizationChainRunner: skipped steps, the end of the run, a null context. */
@isTest
private class TEKCO_AnonymizationChainRunnerTest {

    @isTest
    static void chainRunner_byIdStepWithoutRecords_isSkippedAndRunStillFinalizes() {
        TEKCO_AnonymizationGuard.isSandboxCached = true;
        TEKCO_AnonymizationAuditLog__c log = TEKCO_AnonymizationTestFactory.newLog();

        TEKCO_AnonymizationRunContext ctx = TEKCO_AnonymizationTestFactory.contextFor(log.Id, 0, 0);
        ctx.byId = true;
        ctx.addStep(TEKCO_AnonymizationRunContext.PHASE_FIELD, 'Account');  // no ids for Account

        Test.startTest();
        Id jobId = TEKCO_AnonymizationChainRunner.startNext(ctx);
        Test.stopTest();

        System.assertEquals(null, jobId, 'A By ID step with no resolved record starts no batch');

        TEKCO_AnonymizationAuditLog__c result = [
            SELECT TEKCO_Status__c FROM TEKCO_AnonymizationAuditLog__c WHERE Id = :log.Id
        ];
        System.assertEquals('Success', result.TEKCO_Status__c,
            'Skipping the last step still closes the run instead of leaving it Running');
    }

    @isTest
    static void chainRunner_withNoStepLeft_finalizesTheRun() {
        TEKCO_AnonymizationGuard.isSandboxCached = true;
        TEKCO_AnonymizationAuditLog__c log = TEKCO_AnonymizationTestFactory.newLog();

        TEKCO_AnonymizationRunContext ctx = TEKCO_AnonymizationTestFactory.contextFor(log.Id, 42, 0);

        Test.startTest();
        Id jobId = TEKCO_AnonymizationChainRunner.startNext(ctx);
        Test.stopTest();

        System.assertEquals(null, jobId, 'No batch is started when the plan is empty');

        TEKCO_AnonymizationAuditLog__c result = [
            SELECT TEKCO_Status__c, TEKCO_EndTime__c, TEKCO_RecordsProcessed__c
            FROM TEKCO_AnonymizationAuditLog__c WHERE Id = :log.Id
        ];
        System.assertEquals('Success', result.TEKCO_Status__c, 'Run closed as Success');
        System.assertNotEquals(null, result.TEKCO_EndTime__c, 'End time stamped');
        System.assertEquals(42, result.TEKCO_RecordsProcessed__c,
            'The context counters are what the audit log records');
    }

    @isTest
    static void chainRunner_nullContext_isANoOp() {
        Test.startTest();
        Id jobId = TEKCO_AnonymizationChainRunner.startNext(null);
        Test.stopTest();
        System.assertEquals(null, jobId, 'A null context must not throw');
    }

    @isTest
    static void chainRunner_startedStep_recordsItsJobOnTheLog() {
        TEKCO_AnonymizationGuard.isSandboxCached = true;
        TEKCO_AnonymizationAuditLog__c log = TEKCO_AnonymizationTestFactory.newLog();

        TEKCO_AnonymizationRunContext ctx = TEKCO_AnonymizationTestFactory.contextFor(log.Id, 0, 0);
        ctx.addStep(TEKCO_AnonymizationRunContext.PHASE_FIELD, 'Account');

        Test.startTest();
        Id jobId = TEKCO_AnonymizationChainRunner.startNext(ctx);
        TEKCO_AnonymizationAuditLog__c running = [
            SELECT TEKCO_JobId__c FROM TEKCO_AnonymizationAuditLog__c WHERE Id = :log.Id
        ];
        Test.stopTest();

        System.assertNotEquals(null, jobId, 'The step starts a batch');
        System.assertEquals(String.valueOf(jobId), running.TEKCO_JobId__c,
            'Each step records its job, so the concurrency guard sees the run as live');
    }
    @isTest
    static void assertSandboxOrClose_returnsTrueInSandbox() {
        TEKCO_AnonymizationGuard.isSandboxCached = true;

        Test.startTest();
        Boolean ok = TEKCO_AnonymizationChainRunner.assertSandboxOrClose(null, null);
        Test.stopTest();

        System.assertEquals(true, ok, 'Sandbox → batch proceeds');
    }

    @isTest
    static void assertSandboxOrClose_closesAuditLogOnProduction() {
        TEKCO_AnonymizationAuditLog__c log = new TEKCO_AnonymizationAuditLog__c(
            TEKCO_Status__c = 'Running', TEKCO_StartTime__c = Datetime.now()
        );
        insert log;

        TEKCO_AnonymizationGuard.isSandboxCached = false;

        Test.startTest();
        Boolean ok = TEKCO_AnonymizationChainRunner.assertSandboxOrClose(log.Id, null);
        Test.stopTest();

        System.assertEquals(false, ok, 'Production → batch must not proceed');

        TEKCO_AnonymizationAuditLog__c result = [
            SELECT TEKCO_Status__c, TEKCO_ErrorMessage__c
            FROM TEKCO_AnonymizationAuditLog__c WHERE Id = :log.Id
        ];
        System.assertEquals('Failed', result.TEKCO_Status__c,
            'Log closed as Failed rather than left stuck on Running');
        System.assert(result.TEKCO_ErrorMessage__c.containsIgnoreCase('production'),
            'Reason recorded: ' + result.TEKCO_ErrorMessage__c);
    }

    @isTest
    static void recoverAbandonedRuns_restoresTheBypassAndClosesTheLog() {
        TEKCO_AnonymizationBypassService.BypassSnapshot snapshot = TEKCO_AnonymizationBypassService.activate();
        TEKCO_AnonymizationAuditLog__c abandoned = new TEKCO_AnonymizationAuditLog__c(
            TEKCO_Status__c         = 'Running',
            TEKCO_StartTime__c      = Datetime.now().addHours(-2),
            TEKCO_JobId__c          = '707000000000000AAA',
            TEKCO_BypassSnapshot__c = JSON.serialize(snapshot)
        );
        TEKCO_AnonymizationAuditLog__c unrecorded = new TEKCO_AnonymizationAuditLog__c(
            TEKCO_Status__c       = 'Running',
            TEKCO_StartTime__c    = Datetime.now().addHours(-3),
            TEKCO_JobId__c        = '707000000000001AAA',
            TEKCO_ErrorMessage__c = 'error from an earlier step'
        );
        insert new List<TEKCO_AnonymizationAuditLog__c>{ abandoned, unrecorded };

        Test.startTest();
        Integer recovered = TEKCO_AnonymizationChainRunner.recoverAbandonedRuns();
        Test.stopTest();

        System.assertEquals(2, recovered, 'Both abandoned runs are counted');
        Map<Id, TEKCO_AnonymizationAuditLog__c> logs = new Map<Id, TEKCO_AnonymizationAuditLog__c>([
            SELECT TEKCO_Status__c, TEKCO_EndTime__c, TEKCO_ErrorMessage__c
            FROM TEKCO_AnonymizationAuditLog__c WHERE Id IN :new List<Id>{ abandoned.Id, unrecorded.Id }
        ]);
        System.assertEquals('Failed', logs.get(abandoned.Id).TEKCO_Status__c);
        System.assertNotEquals(null, logs.get(abandoned.Id).TEKCO_EndTime__c);
        System.assert(logs.get(abandoned.Id).TEKCO_ErrorMessage__c.startsWith('Closed after its job'),
            logs.get(abandoned.Id).TEKCO_ErrorMessage__c);
        System.assert(logs.get(abandoned.Id).TEKCO_ErrorMessage__c.contains('was restored'),
            logs.get(abandoned.Id).TEKCO_ErrorMessage__c);
        System.assertEquals('Failed', logs.get(unrecorded.Id).TEKCO_Status__c);
        System.assert(logs.get(unrecorded.Id).TEKCO_ErrorMessage__c.contains('was not recorded'),
            logs.get(unrecorded.Id).TEKCO_ErrorMessage__c);
        System.assert(logs.get(unrecorded.Id).TEKCO_ErrorMessage__c.endsWith('error from an earlier step'),
            'The run\'s own errors are kept after the closing message');
        System.assertEquals(UserInfo.getUserId(), snapshot.userId, 'The snapshot names whose bypass it is');
    }

    @isTest
    static void recoverAbandonedRuns_anUnreadableSnapshotStillClosesTheLog() {
        TEKCO_AnonymizationAuditLog__c log = new TEKCO_AnonymizationAuditLog__c(
            TEKCO_Status__c         = 'Running',
            TEKCO_StartTime__c      = Datetime.now().addHours(-2),
            TEKCO_JobId__c          = '707000000000000AAA',
            TEKCO_BypassSnapshot__c = 'not a snapshot'
        );
        insert log;

        Integer recovered = TEKCO_AnonymizationChainRunner.recoverAbandonedRuns();

        TEKCO_AnonymizationAuditLog__c closed = [
            SELECT TEKCO_Status__c, TEKCO_ErrorMessage__c FROM TEKCO_AnonymizationAuditLog__c WHERE Id = :log.Id
        ];
        System.assertEquals(1, recovered);
        System.assertEquals('Failed', closed.TEKCO_Status__c, 'Later launches are not blocked');
        System.assert(closed.TEKCO_ErrorMessage__c.contains('could not be restored'), closed.TEKCO_ErrorMessage__c);
    }

    @isTest
    static void recoverAbandonedRuns_leavesALiveLaunchAlone() {
        TEKCO_AnonymizationAuditLog__c justLaunched = new TEKCO_AnonymizationAuditLog__c(
            TEKCO_Status__c = 'Running', TEKCO_StartTime__c = Datetime.now()
        );
        insert justLaunched;

        TEKCO_AnonymizationChainRunner.recoverAbandonedRuns();

        System.assertEquals('Running',
            [SELECT TEKCO_Status__c FROM TEKCO_AnonymizationAuditLog__c WHERE Id = :justLaunched.Id].TEKCO_Status__c,
            'A launch under five minutes old with no job yet is treated as live');
    }

    @isTest
    static void recoverAbandonedRuns_anAbortedJobClosesTheLogAsAborted() {
        TEKCO_AnonymizationAuditLog__c log = new TEKCO_AnonymizationAuditLog__c(
            TEKCO_Status__c = 'Running', TEKCO_StartTime__c = Datetime.now().addHours(-1)
        );
        insert log;
        TEKCO_AnonymizationRunContext ctx = new TEKCO_AnonymizationRunContext();
        ctx.auditLogId = log.Id;

        Test.startTest();
        Id jobId = Database.executeBatch(new TEKCO_AnonymizationFieldBatch('Account', ctx));
        System.abortJob(jobId);
        log.TEKCO_JobId__c = jobId;
        update log;
        TEKCO_AnonymizationChainRunner.recoverAbandonedRuns();
        Test.stopTest();

        TEKCO_AnonymizationAuditLog__c closed = [
            SELECT TEKCO_Status__c, TEKCO_ErrorMessage__c FROM TEKCO_AnonymizationAuditLog__c WHERE Id = :log.Id
        ];
        System.assertEquals('Aborted', closed.TEKCO_Status__c, closed.TEKCO_ErrorMessage__c);
        System.assert(closed.TEKCO_ErrorMessage__c.contains('ended as Aborted'), closed.TEKCO_ErrorMessage__c);
    }
}
