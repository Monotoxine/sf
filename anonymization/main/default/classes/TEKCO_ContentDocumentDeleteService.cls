/**
 * @description Phase 2 delete logic, called from TEKCO_ContentDocumentBatch.
 */
public inherited sharing class TEKCO_ContentDocumentDeleteService {

    private static final Integer DML_ROW_RESERVE = 200;

    public static TEKCO_AnonymizationRunContext.DeleteOutcome deleteForParentIds(Set<Id> parentIds) {
        TEKCO_AnonymizationRunContext.DeleteOutcome outcome = new TEKCO_AnonymizationRunContext.DeleteOutcome();
        if (parentIds == null || parentIds.isEmpty()) return outcome;

        deleteServiceReports(parentIds, outcome);
        deleteContentDocuments(parentIds, outcome);
        deleteAttachments(parentIds, outcome);
        return outcome;
    }

    private static void deleteServiceReports(Set<Id> parentIds, TEKCO_AnonymizationRunContext.DeleteOutcome outcome) {
        if (!TEKCO_AnonymizationOrgConfigService.hasObject('ServiceReport')) return;
        try {
            List<SObject> serviceReports = Database.query(
                'SELECT Id FROM ServiceReport WHERE ParentId IN :parentIds'
            );
            deleteAll(serviceReports, 'ServiceReport', outcome);
        } catch (Exception e) {
            TEKCO_AnonymizationRunContext.addCapped(outcome.errors, 'ServiceReport: ' + e.getMessage());
        }
    }

    private static void deleteContentDocuments(Set<Id> parentIds, TEKCO_AnonymizationRunContext.DeleteOutcome outcome) {
        Set<Id> contentDocumentIds = new Set<Id>();
        for (ContentDocumentLink cdl : [
            SELECT ContentDocumentId
            FROM ContentDocumentLink
            WHERE LinkedEntityId IN :parentIds
        ]) {
            contentDocumentIds.add(cdl.ContentDocumentId);
        }
        if (contentDocumentIds.isEmpty()) return;

        List<ContentDocument> toDelete = new List<ContentDocument>();
        for (Id cdId : contentDocumentIds) toDelete.add(new ContentDocument(Id = cdId));
        deleteAll(toDelete, 'ContentDocument', outcome);
    }

    private static void deleteAttachments(Set<Id> parentIds, TEKCO_AnonymizationRunContext.DeleteOutcome outcome) {
        deleteAll(
            [SELECT Id FROM Attachment WHERE ParentId IN :parentIds],
            'Attachment',
            outcome
        );
    }

    private static void deleteAll(List<SObject> records, String label, TEKCO_AnonymizationRunContext.DeleteOutcome outcome) {
        if (records == null || records.isEmpty()) return;

        Integer budget = Limits.getLimitDmlRows() - Limits.getDmlRows() - DML_ROW_RESERVE;

        Integer processed = 0;
        while (processed < records.size() && budget > 0) {
            Integer sliceSize = Math.min(Math.min(budget, 10000), records.size() - processed);
            List<SObject> slice = new List<SObject>();
            for (Integer i = processed; i < processed + sliceSize; i++) slice.add(records[i]);

            for (Database.DeleteResult dr : Database.delete(slice, false)) {
                if (dr.isSuccess()) {
                    outcome.recordsDeleted++;
                } else {
                    outcome.recordsFailed++;
                    TEKCO_AnonymizationRunContext.addCapped(outcome.errors,
                        TEKCO_AnonymizationRunContext.dmlErrorLine(label, dr.getId(), dr.getErrors()));
                }
            }
            processed += sliceSize;
            budget = Limits.getLimitDmlRows() - Limits.getDmlRows() - DML_ROW_RESERVE;
        }

        if (processed < records.size()) {
            Integer remaining = records.size() - processed;
            outcome.recordsFailed += remaining;
            TEKCO_AnonymizationRunContext.addCapped(outcome.errors, label + ': DML row limit reached, ' + remaining
                + ' record(s) not deleted. Re-run the anonymization to remove the remainder.');
        }
    }
}
