@isTest
private class TEKCO_AnonymizationAuditServiceTest {

    @isTest
    static void finalize_noFailures_marksSuccess() {
        TEKCO_AnonymizationAuditLog__c log = TEKCO_AnonymizationTestFactory.newLog();

        Test.startTest();
        TEKCO_AnonymizationAuditService.finalize(log.Id, 10, 0, 2, 3, 0, new List<String>());
        Test.stopTest();

        TEKCO_AnonymizationAuditLog__c result = [
            SELECT TEKCO_Status__c, TEKCO_RecordsProcessed__c, TEKCO_RecordsFailed__c,
                   TEKCO_DocumentsDeleted__c, TEKCO_HistoryRecordsDeleted__c,
                   TEKCO_EndTime__c, TEKCO_ErrorMessage__c
            FROM TEKCO_AnonymizationAuditLog__c WHERE Id = :log.Id
        ];
        System.assertEquals('Success', result.TEKCO_Status__c, 'No failures → Success');
        System.assertEquals(10, result.TEKCO_RecordsProcessed__c);
        System.assertEquals(0,  result.TEKCO_RecordsFailed__c);
        System.assertEquals(2,  result.TEKCO_DocumentsDeleted__c);
        System.assertEquals(3,  result.TEKCO_HistoryRecordsDeleted__c);
        System.assertNotEquals(null, result.TEKCO_EndTime__c, 'End time stamped');
        System.assertEquals(null, result.TEKCO_ErrorMessage__c, 'No errors → null message');
    }

    @isTest
    static void finalize_withFailures_marksPartial() {
        TEKCO_AnonymizationAuditLog__c log = TEKCO_AnonymizationTestFactory.newLog();

        Test.startTest();
        TEKCO_AnonymizationAuditService.finalize(
            log.Id, 8, 2, 0, 0, 0, new List<String>{ 'err one', 'err two' }
        );
        Test.stopTest();

        TEKCO_AnonymizationAuditLog__c result = [
            SELECT TEKCO_Status__c, TEKCO_RecordsFailed__c, TEKCO_ErrorMessage__c
            FROM TEKCO_AnonymizationAuditLog__c WHERE Id = :log.Id
        ];
        System.assertEquals('Partial', result.TEKCO_Status__c, 'Failures → Partial');
        System.assertEquals(2, result.TEKCO_RecordsFailed__c);
        System.assert(result.TEKCO_ErrorMessage__c.contains('err one'), 'Errors joined into message');
        System.assert(result.TEKCO_ErrorMessage__c.contains('err two'));
    }

    @isTest
    static void markRunning_keepsRunningAndLeavesEndTimeNull() {
        TEKCO_AnonymizationAuditLog__c log = TEKCO_AnonymizationTestFactory.newLog();

        Test.startTest();
        TEKCO_AnonymizationAuditService.markRunning(log.Id, 5, 1, new List<String>{ 'partial err' }, null);
        Test.stopTest();

        TEKCO_AnonymizationAuditLog__c result = [
            SELECT TEKCO_Status__c, TEKCO_RecordsProcessed__c, TEKCO_RecordsFailed__c,
                   TEKCO_EndTime__c
            FROM TEKCO_AnonymizationAuditLog__c WHERE Id = :log.Id
        ];
        System.assertEquals('Running', result.TEKCO_Status__c, 'Still running mid-chain');
        System.assertEquals(5, result.TEKCO_RecordsProcessed__c, 'Progress persisted');
        System.assertEquals(1, result.TEKCO_RecordsFailed__c);
        System.assertEquals(null, result.TEKCO_EndTime__c, 'Chain not finished → no end time');
    }

    @isTest
    static void closeFailed_marksFailedAndAppendsChainError() {
        TEKCO_AnonymizationAuditLog__c log = TEKCO_AnonymizationTestFactory.newLog();

        Test.startTest();
        TEKCO_AnonymizationAuditService.closeFailed(
            log.Id, 3, 1, 0, 0, new List<String>{ 'record err' }, 'chain blew up'
        );
        Test.stopTest();

        TEKCO_AnonymizationAuditLog__c result = [
            SELECT TEKCO_Status__c, TEKCO_EndTime__c, TEKCO_ErrorMessage__c
            FROM TEKCO_AnonymizationAuditLog__c WHERE Id = :log.Id
        ];
        System.assertEquals('Failed', result.TEKCO_Status__c);
        System.assertNotEquals(null, result.TEKCO_EndTime__c);
        System.assert(result.TEKCO_ErrorMessage__c.contains('record err'), 'Record errors kept');
        System.assert(result.TEKCO_ErrorMessage__c.contains('chain blew up'), 'Chain error appended');
    }

    @isTest
    static void persist_nullLogId_isNoOp() {
        Test.startTest();
        TEKCO_AnonymizationAuditService.finalize(null, 1, 0, 0, 0, 0, new List<String>());
        TEKCO_AnonymizationAuditService.markRunning(null, 1, 0, new List<String>(), null);
        TEKCO_AnonymizationAuditService.closeFailed(null, 1, 0, 0, 0, new List<String>(), 'x');
        Test.stopTest();

        System.assert(true, 'Null audit log id handled without exception');
    }

    @isTest
    static void finalize_withFailedChunks_marksPartial() {
        TEKCO_AnonymizationAuditLog__c log = TEKCO_AnonymizationTestFactory.newLog();

        Test.startTest();
        TEKCO_AnonymizationAuditService.finalize(log.Id, 10, 0, 0, 0, 1, new List<String>{ 'chunk' });
        Test.stopTest();

        TEKCO_AnonymizationAuditLog__c result = [
            SELECT TEKCO_Status__c FROM TEKCO_AnonymizationAuditLog__c WHERE Id = :log.Id
        ];
        System.assertEquals('Partial', result.TEKCO_Status__c, 'A rolled-back chunk is not a Success');
    }

    @isTest
    static void finalize_withMoreErrorsThanTheFieldHolds_stillClosesTheLog() {
        TEKCO_AnonymizationAuditLog__c log = TEKCO_AnonymizationTestFactory.newLog();
        List<String> errors = new List<String>();
        for (Integer i = 0; i < TEKCO_AnonymizationRunContext.MAX_ACCUMULATED_ERRORS; i++) {
            errors.add('x'.repeat(TEKCO_AnonymizationRunContext.MAX_ERROR_MSG_LENGTH));
        }

        Test.startTest();
        TEKCO_AnonymizationAuditService.finalize(log.Id, 10, 1, 0, 0, 0, errors);
        Test.stopTest();

        TEKCO_AnonymizationAuditLog__c result = [
            SELECT TEKCO_Status__c, TEKCO_EndTime__c, TEKCO_ErrorMessage__c
            FROM TEKCO_AnonymizationAuditLog__c WHERE Id = :log.Id
        ];
        System.assertEquals('Partial', result.TEKCO_Status__c, 'The log is closed, not left Running');
        System.assertNotEquals(null, result.TEKCO_EndTime__c, 'End time stamped');
        System.assertEquals(
            TEKCO_AnonymizationAuditLog__c.TEKCO_ErrorMessage__c.getDescribe().getLength(),
            result.TEKCO_ErrorMessage__c.length(),
            'The message is cut to the field length'
        );
    }

    @isTest
    static void markRunning_withJobId_recordsIt() {
        TEKCO_AnonymizationAuditLog__c log = TEKCO_AnonymizationTestFactory.newLog();
        Id jobId = '707000000000001AAA';

        Test.startTest();
        TEKCO_AnonymizationAuditService.markRunning(log.Id, 0, 0, new List<String>(), jobId);
        Test.stopTest();

        TEKCO_AnonymizationAuditLog__c result = [
            SELECT TEKCO_JobId__c FROM TEKCO_AnonymizationAuditLog__c WHERE Id = :log.Id
        ];
        System.assertEquals(String.valueOf(jobId), result.TEKCO_JobId__c, 'The running job is recorded');
    }

    @isTest
    static void open_createsARunningLog() {
        Id logId = TEKCO_AnonymizationAuditService.open(true, 'BY_ID (1 record(s))', 'Account', '{}');

        TEKCO_AnonymizationAuditLog__c log = [
            SELECT TEKCO_Status__c, TEKCO_RunMode__c, TEKCO_BypassSnapshot__c, TEKCO_StartTime__c
            FROM TEKCO_AnonymizationAuditLog__c WHERE Id = :logId
        ];
        System.assertEquals(TEKCO_AnonymizationAuditService.STATUS_RUNNING, log.TEKCO_Status__c);
        System.assertEquals(TEKCO_AnonymizationAuditService.RUN_MODE_BY_ID, log.TEKCO_RunMode__c);
        System.assertEquals('{}', log.TEKCO_BypassSnapshot__c);
        System.assertNotEquals(null, log.TEKCO_StartTime__c);
        System.assertEquals(1, TEKCO_AnonymizationAuditService.runningLogs().size());
    }

    @isTest
    static void recordRefused_closesTheLogWithTheReason() {
        TEKCO_AnonymizationAuditService.recordRefused('ALL', 'ALL', 'Scheduled run not started: busy');

        TEKCO_AnonymizationAuditLog__c log = [
            SELECT TEKCO_Status__c, TEKCO_ErrorMessage__c, TEKCO_EndTime__c FROM TEKCO_AnonymizationAuditLog__c
        ];
        System.assertEquals(TEKCO_AnonymizationAuditService.STATUS_REFUSED, log.TEKCO_Status__c);
        System.assert(log.TEKCO_ErrorMessage__c.contains('busy'));
        System.assertNotEquals(null, log.TEKCO_EndTime__c);
        System.assertEquals(0, TEKCO_AnonymizationAuditService.runningLogs().size());
    }
}
