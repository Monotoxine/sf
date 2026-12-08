public inherited sharing class TEKCO_AnonymizationAuditService {

    public static final String STATUS_RUNNING = 'Running';
    public static final String STATUS_SUCCESS = 'Success';
    public static final String STATUS_PARTIAL = 'Partial';
    public static final String STATUS_FAILED  = 'Failed';
    public static final String STATUS_ABORTED = 'Aborted';
    public static final String STATUS_REFUSED = 'Refused';

    public static final String RUN_MODE_BY_ID       = 'BY_ID';
    public static final String RUN_MODE_BY_CRITERIA = 'BY_CRITERIA';

    public static String byIdFilterLabel(Integer recordCount) {
        return RUN_MODE_BY_ID + ' (' + recordCount + ' record(s))';
    }

    public static List<TEKCO_AnonymizationAuditLog__c> recentLogs(String runMode) {
        String legacyRuns = runMode == RUN_MODE_BY_ID
            ? 'TEKCO_BrandFilter__c LIKE :byIdPrefix'
            : '(NOT TEKCO_BrandFilter__c LIKE :byIdPrefix)';
        return Database.queryWithBinds(
            'SELECT Name, TEKCO_ObjectApiName__c, TEKCO_BrandFilter__c, TEKCO_Status__c,'
            + ' TEKCO_RecordsProcessed__c, TEKCO_RecordsFailed__c,'
            + ' TEKCO_DocumentsDeleted__c, TEKCO_HistoryRecordsDeleted__c,'
            + ' TEKCO_StartTime__c, TEKCO_EndTime__c, TEKCO_JobId__c, TEKCO_RunMode__c,'
            + ' TEKCO_TriggeredBy__r.Name, TEKCO_ErrorMessage__c'
            + ' FROM TEKCO_AnonymizationAuditLog__c'
            + ' WHERE (TEKCO_RunMode__c = :runMode OR (TEKCO_RunMode__c = null AND ' + legacyRuns + '))'
            + ' ORDER BY TEKCO_StartTime__c DESC LIMIT 20',
            new Map<String, Object>{ 'runMode' => runMode, 'byIdPrefix' => RUN_MODE_BY_ID + '%' },
            AccessLevel.SYSTEM_MODE
        );
    }

    public static List<TEKCO_AnonymizationAuditLog__c> runningLogs() {
        return [
            SELECT Id, Name, TEKCO_JobId__c, TEKCO_StartTime__c, TEKCO_TriggeredBy__r.Name,
                   TEKCO_BypassSnapshot__c, TEKCO_ErrorMessage__c
            FROM TEKCO_AnonymizationAuditLog__c
            WHERE TEKCO_Status__c = :STATUS_RUNNING
            ORDER BY TEKCO_StartTime__c DESC
            LIMIT 50
        ];
    }

    public static Id open(Boolean byId, String brandFilterLabel, String objectsLabel, String bypassSnapshot) {
        TEKCO_AnonymizationAuditLog__c auditLog = new TEKCO_AnonymizationAuditLog__c(
            TEKCO_TriggeredBy__c    = UserInfo.getUserId(),
            TEKCO_BrandFilter__c    = brandFilterLabel,
            TEKCO_ObjectApiName__c  = objectsLabel,
            TEKCO_Status__c         = STATUS_RUNNING,
            TEKCO_RunMode__c        = byId == true ? RUN_MODE_BY_ID : RUN_MODE_BY_CRITERIA,
            TEKCO_BypassSnapshot__c = bypassSnapshot,
            TEKCO_StartTime__c      = Datetime.now()
        );
        insert auditLog;
        return auditLog.Id;
    }

    public static void recordRefused(String brandFilterLabel, String objectsLabel, String reason) {
        Datetime now = Datetime.now();
        insert new TEKCO_AnonymizationAuditLog__c(
            TEKCO_TriggeredBy__c   = UserInfo.getUserId(),
            TEKCO_BrandFilter__c   = brandFilterLabel,
            TEKCO_ObjectApiName__c = objectsLabel,
            TEKCO_RunMode__c       = RUN_MODE_BY_CRITERIA,
            TEKCO_Status__c        = STATUS_REFUSED,
            TEKCO_StartTime__c     = now,
            TEKCO_EndTime__c       = now,
            TEKCO_ErrorMessage__c  = errorMessage(new List<String>{ reason })
        );
    }

    public static void finalize(
        Id auditLogId, Integer recordsProcessed, Integer recordsFailed,
        Integer documentsDeleted, Integer historyRecordsDeleted, Integer chunksFailed,
        List<String> errors
    ) {
        Boolean partial = recordsFailed > 0 || (chunksFailed != null && chunksFailed > 0);
        persist(auditLogId, recordsProcessed, recordsFailed,
                documentsDeleted, historyRecordsDeleted,
                partial ? STATUS_PARTIAL : STATUS_SUCCESS, Datetime.now(), errors, null);
    }

    /** Also records the job now running, which the concurrency guard checks. */
    public static void markRunning(
        Id auditLogId, Integer recordsProcessed, Integer recordsFailed, List<String> errors,
        Id jobId
    ) {
        persist(auditLogId, recordsProcessed, recordsFailed,
                null, null, STATUS_RUNNING, null, errors, jobId);
    }

    public static void closeFailed(
        Id auditLogId, Integer recordsProcessed, Integer recordsFailed,
        Integer documentsDeleted, Integer historyRecordsDeleted,
        List<String> errors, String chainError
    ) {
        persist(auditLogId, recordsProcessed, recordsFailed,
                documentsDeleted, historyRecordsDeleted,
                STATUS_FAILED, Datetime.now(), combined(errors, chainError), null);
    }

    public static void closeAbandoned(Id auditLogId, String status, String message, String previousErrors) {
        List<String> errors = new List<String>{ message };
        if (String.isNotBlank(previousErrors)) errors.add(previousErrors);
        persist(auditLogId, null, null, null, null, status, Datetime.now(), errors, null);
    }

    private static List<String> combined(List<String> errors, String chainError) {
        List<String> all = new List<String>(errors);
        all.add('Chain error in finish(): ' + chainError);
        return all;
    }

    private static void persist(
        Id auditLogId, Integer recordsProcessed, Integer recordsFailed,
        Integer documentsDeleted, Integer historyRecordsDeleted,
        String status, Datetime endTime, List<String> errors, Id jobId
    ) {
        if (auditLogId == null) return;
        try {
            TEKCO_AnonymizationAuditLog__c log = new TEKCO_AnonymizationAuditLog__c(
                Id                    = auditLogId,
                TEKCO_Status__c       = status,
                TEKCO_EndTime__c      = endTime,
                TEKCO_ErrorMessage__c = errorMessage(errors)
            );
            if (jobId                 != null) log.TEKCO_JobId__c                 = String.valueOf(jobId);
            if (recordsProcessed      != null) log.TEKCO_RecordsProcessed__c      = recordsProcessed;
            if (recordsFailed         != null) log.TEKCO_RecordsFailed__c         = recordsFailed;
            if (documentsDeleted      != null) log.TEKCO_DocumentsDeleted__c      = documentsDeleted;
            if (historyRecordsDeleted != null) log.TEKCO_HistoryRecordsDeleted__c = historyRecordsDeleted;
            update log;
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR,
                'Failed to persist audit log ' + auditLogId + ': ' + e.getMessage());
        }
    }

    /** The joined errors, cut to what TEKCO_ErrorMessage__c can hold. */
    @TestVisible
    private static String errorMessage(List<String> errors) {
        if (errors == null || errors.isEmpty()) return null;
        String message = String.join(errors, '\n');
        Integer maxLength = TEKCO_AnonymizationAuditLog__c.TEKCO_ErrorMessage__c.getDescribe().getLength();
        return message.length() > maxLength ? message.abbreviate(maxLength) : message;
    }
}
