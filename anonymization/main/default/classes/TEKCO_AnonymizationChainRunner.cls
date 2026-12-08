/**
 * @description Decides which batch runs next, and ends the run (bypass restore, audit log).
 */
public without sharing class TEKCO_AnonymizationChainRunner {

    public static Id startNext(TEKCO_AnonymizationRunContext ctx) {
        if (ctx == null) return null;

        try {
            while (ctx.hasSteps()) {
                String step  = ctx.popStep();
                String phase = TEKCO_AnonymizationRunContext.phaseOf(step);
                String key   = TEKCO_AnonymizationRunContext.keyOf(step);

                Id jobId = startStep(phase, key, ctx);
                if (jobId != null) {
                    TEKCO_AnonymizationAuditService.markRunning(
                        ctx.auditLogId, ctx.recordsProcessed, ctx.recordsFailed, ctx.errors, jobId
                    );
                    return jobId;
                }
            }

            complete(ctx);
            return null;
        } catch (Exception e) {
            TEKCO_AnonymizationBypassService.restoreQuietly(ctx.bypassSnapshot);
            TEKCO_AnonymizationAuditService.closeFailed(
                ctx.auditLogId, ctx.recordsProcessed, ctx.recordsFailed,
                ctx.documentsDeleted, ctx.historyRecordsDeleted, ctx.errors, e.getMessage()
            );
            return null;
        }
    }

    private static Id startStep(String phase, String key, TEKCO_AnonymizationRunContext ctx) {
        if (phase == TEKCO_AnonymizationRunContext.PHASE_FIELD) {
            if (ctx.byId && ctx.recordIdsFor(key).isEmpty()) return null;
            return Database.executeBatch(
                new TEKCO_AnonymizationFieldBatch(key, ctx),
                TEKCO_AnonymizationFieldBatch.DEFAULT_BATCH_SIZE
            );
        }

        if (phase == TEKCO_AnonymizationRunContext.PHASE_CD) {
            TEKCO_AnonymizationFieldConfig__mdt config = TEKCO_AnonymizationConfigSelector.configByDevName(key);
            if (config == null || String.isBlank(config.TEKCO_ObjectApiName__c)) return null;
            if (ctx.byId && ctx.recordIdsFor(config.TEKCO_ObjectApiName__c).isEmpty()) return null;
            return Database.executeBatch(
                new TEKCO_ContentDocumentBatch(key, ctx),
                TEKCO_ContentDocumentBatch.batchSizeFor(ctx.byId)
            );
        }

        if (phase == TEKCO_AnonymizationRunContext.PHASE_HISTORY) {
            if (ctx.historyConfigDevNamesFor(key).isEmpty()) return null;
            if (ctx.byId && ctx.recordIdsFor(key).isEmpty()) return null;
            return Database.executeBatch(
                new TEKCO_FieldHistoryBatch(key, ctx),
                TEKCO_FieldHistoryBatch.DEFAULT_BATCH_SIZE
            );
        }

        return null;
    }

    private static void complete(TEKCO_AnonymizationRunContext ctx) {
        TEKCO_AnonymizationBypassService.restore(ctx.bypassSnapshot);
        TEKCO_AnonymizationAuditService.finalize(
            ctx.auditLogId, ctx.recordsProcessed, ctx.recordsFailed,
            ctx.documentsDeleted, ctx.historyRecordsDeleted, ctx.chunksFailed, ctx.errors
        );
    }

    public static Boolean assertSandboxOrClose(
        Id auditLogId,
        TEKCO_AnonymizationBypassService.BypassSnapshot bypassSnapshot
    ) {
        try {
            TEKCO_AnonymizationGuard.assertIsSandbox();
            return true;
        } catch (Exception e) {
            TEKCO_AnonymizationBypassService.restoreQuietly(bypassSnapshot);
            TEKCO_AnonymizationAuditService.closeFailed(
                auditLogId, null, null, null, null, new List<String>(), e.getMessage()
            );
            return false;
        }
    }

    public static void endStep(
        Id jobId, String stepLabel, TEKCO_AnonymizationRunContext ctx, List<String> errors, Integer recordsFailed
    ) {
        ctx.addErrors(errors);
        ctx.addFailed(recordsFailed);
        recordChunkFailures(jobId, stepLabel, ctx);
        startNext(ctx);
    }

    /** Counts the chunks of a finished batch that threw and were rolled back. */
    public static void recordChunkFailures(Id jobId, String stepLabel, TEKCO_AnonymizationRunContext ctx) {
        if (jobId == null || ctx == null) return;
        List<AsyncApexJob> jobs = [
            SELECT NumberOfErrors, ExtendedStatus FROM AsyncApexJob WHERE Id = :jobId LIMIT 1
        ];
        if (jobs.isEmpty() || jobs[0].NumberOfErrors == null || jobs[0].NumberOfErrors == 0) return;
        ctx.addChunksFailed(jobs[0].NumberOfErrors);
        ctx.addErrors(new List<String>{
            stepLabel + ': ' + jobs[0].NumberOfErrors
            + ' chunk(s) rolled back, their records left unchanged: ' + jobs[0].ExtendedStatus
        });
    }

    public static Integer recoverAbandonedRuns() {
        Integer recovered = 0;
        for (TEKCO_AnonymizationGuard.AbandonedRun run : TEKCO_AnonymizationGuard.abandonedRuns()) {
            String ending = 'Closed after its job '
                + (run.job != null ? 'ended as ' + run.job.Status : 'never started or no longer exists')
                + ' without reaching finish(). ';
            if (String.isNotBlank(run.log.TEKCO_BypassSnapshot__c)) {
                try {
                    TEKCO_AnonymizationBypassService.restore(
                        TEKCO_AnonymizationBypassService.deserialize(run.log.TEKCO_BypassSnapshot__c)
                    );
                    ending += 'The automation bypass of the user who launched it was restored.';
                } catch (Exception e) {
                    ending += 'Its bypass could not be restored (' + e.getMessage()
                        + '): check the bypass settings of the user who launched it.';
                }
            } else {
                ending += 'Its bypass state was not recorded: check the bypass settings of the user who launched it.';
            }
            TEKCO_AnonymizationAuditService.closeAbandoned(
                run.log.Id,
                run.job != null && run.job.Status == 'Aborted'
                    ? TEKCO_AnonymizationAuditService.STATUS_ABORTED
                    : TEKCO_AnonymizationAuditService.STATUS_FAILED,
                ending,
                run.log.TEKCO_ErrorMessage__c
            );
            recovered++;
        }
        return recovered;
    }
}
