# Anonymization - Monitoring

SOQL queries to follow a run and check what it left behind. They only read data. Run them in
Developer Console > Query Editor (or Workbench) and replace the values in `<...>`.

How it fits together: one run writes **one audit log record**
(`TEKCO_AnonymizationAuditLog__c`) and runs **one batch job per step**, one after the other. The
log keeps the Id of the job of the current step in `TEKCO_JobId__c`.

| Step | Batch class | One job per |
|---|---|---|
| Fields | `TEKCO_AnonymizationFieldBatch` | object |
| Files | `TEKCO_ContentDocumentBatch` | file rule |
| Field history | `TEKCO_FieldHistoryBatch` | object |

## 1. Is a run in progress?

Runs whose log says `Running`:

```sql
SELECT Name, TEKCO_RunMode__c, TEKCO_ObjectApiName__c, TEKCO_BrandFilter__c, TEKCO_JobId__c,
       TEKCO_TriggeredBy__r.Name, TEKCO_StartTime__c
FROM TEKCO_AnonymizationAuditLog__c
WHERE TEKCO_Status__c = 'Running'
ORDER BY TEKCO_StartTime__c DESC
```

Batch jobs of the tool that are still alive:

```sql
SELECT Id, ApexClass.Name, Status, JobItemsProcessed, TotalJobItems, NumberOfErrors,
       CreatedBy.Name, CreatedDate
FROM AsyncApexJob
WHERE JobType = 'BatchApex' AND ApexClass.Name LIKE 'TEKCO_%'
  AND Status IN ('Holding', 'Queued', 'Preparing', 'Processing')
ORDER BY CreatedDate DESC
```

The job of one run, from its `TEKCO_JobId__c`:

```sql
SELECT Id, ApexClass.Name, Status, JobItemsProcessed, TotalJobItems, NumberOfErrors,
       ExtendedStatus, CreatedDate, CompletedDate
FROM AsyncApexJob
WHERE Id = '<TEKCO_JobId__c>'
```

**Reading the result.** A run is really in progress when its job is `Holding`, `Queued`,
`Preparing` or `Processing`, or when it has no job yet and started less than 5 minutes ago. The
tool uses the same rule. A log on `Running` whose job is `Aborted`, `Failed` or `Completed` was
aborted or died: click **Restore bypass** (see the Usage tab, section 6).

## 2. Jobs, step by step

`JobItemsProcessed / TotalJobItems` is the progress of a job, in chunks: 200 records for fields,
500 parents for files (100 in By ID), 2,000 history rows.

All jobs of the tool today, in the order they ran:

```sql
SELECT Id, ApexClass.Name, Status, JobItemsProcessed, TotalJobItems, NumberOfErrors,
       ExtendedStatus, CreatedDate, CompletedDate
FROM AsyncApexJob
WHERE ApexClass.Name IN ('TEKCO_AnonymizationFieldBatch', 'TEKCO_ContentDocumentBatch',
                         'TEKCO_FieldHistoryBatch')
  AND CreatedDate = TODAY
ORDER BY CreatedDate
```

To follow one step only, keep one class in the `IN`:

- fields: `'TEKCO_AnonymizationFieldBatch'`
- files: `'TEKCO_ContentDocumentBatch'`
- field history: `'TEKCO_FieldHistoryBatch'`

A job does not say which object or rule it handles. The jobs of one run follow the step order:
fields of every object, then files, then history.

Jobs with failed chunks in the last 7 days:

```sql
SELECT Id, ApexClass.Name, Status, NumberOfErrors, ExtendedStatus, CreatedDate
FROM AsyncApexJob
WHERE ApexClass.Name LIKE 'TEKCO_%' AND NumberOfErrors > 0 AND CreatedDate = LAST_N_DAYS:7
ORDER BY CreatedDate DESC
```

A failed chunk is rolled back: its records keep their values. The tool also writes the message on
the audit log.

## 3. Scheduled runs

```sql
SELECT Id, Status, CronTriggerId, CronTrigger.CronJobDetail.Name, CronTrigger.State,
       CronTrigger.PreviousFireTime, CronTrigger.NextFireTime
FROM AsyncApexJob
WHERE JobType = 'ScheduledApex' AND ApexClass.Name = 'TEKCO_AnonymizationScheduler'
```

More than one line means more than one schedule: keep one (Usage tab, section 7). A scheduled
launch that was refused leaves a log with status `Refused` (section 4).

## 4. Audit log

The last 20 runs:

```sql
SELECT Name, TEKCO_Status__c, TEKCO_RunMode__c, TEKCO_ObjectApiName__c, TEKCO_BrandFilter__c,
       TEKCO_RecordsProcessed__c, TEKCO_RecordsFailed__c, TEKCO_DocumentsDeleted__c,
       TEKCO_HistoryRecordsDeleted__c, TEKCO_TriggeredBy__r.Name, TEKCO_StartTime__c,
       TEKCO_EndTime__c
FROM TEKCO_AnonymizationAuditLog__c
ORDER BY TEKCO_StartTime__c DESC
LIMIT 20
```

Add `WHERE TEKCO_RunMode__c = 'BY_ID'` (or `'BY_CRITERIA'`) for one tab only.

The errors of one run:

```sql
SELECT Name, TEKCO_Status__c, TEKCO_JobId__c, TEKCO_ErrorMessage__c
FROM TEKCO_AnonymizationAuditLog__c
WHERE Name = 'ANON-0000123'
```

Runs to look at (not `Success`):

```sql
SELECT Name, TEKCO_Status__c, TEKCO_RunMode__c, TEKCO_ObjectApiName__c, TEKCO_RecordsFailed__c,
       TEKCO_TriggeredBy__r.Name, TEKCO_StartTime__c, TEKCO_ErrorMessage__c
FROM TEKCO_AnonymizationAuditLog__c
WHERE TEKCO_Status__c IN ('Partial', 'Failed', 'Aborted', 'Refused')
ORDER BY TEKCO_StartTime__c DESC
LIMIT 50
```

Totals per status over the last 30 days:

```sql
SELECT TEKCO_Status__c, COUNT(Id) runs, SUM(TEKCO_RecordsProcessed__c) processed,
       SUM(TEKCO_RecordsFailed__c) failed, SUM(TEKCO_DocumentsDeleted__c) files,
       SUM(TEKCO_HistoryRecordsDeleted__c) historyRows
FROM TEKCO_AnonymizationAuditLog__c
WHERE TEKCO_StartTime__c = LAST_N_DAYS:30
GROUP BY TEKCO_Status__c
```

`TEKCO_ErrorMessage__c` is a long text field: it can be read but not filtered.

## 5. Automation bypass

Skip this section where the org config has no bypass (Portugal).

The bypass values a running run saved, and will put back:

```sql
SELECT Name, TEKCO_TriggeredBy__r.Name, TEKCO_BypassSnapshot__c
FROM TEKCO_AnonymizationAuditLog__c
WHERE TEKCO_Status__c = 'Running'
```

The bypass of one user right now:

```sql
SELECT SetupOwner.Name, FIELDS(CUSTOM)
FROM TEKCO_BypassSettings__c
WHERE SetupOwnerId = '<user Id>'
LIMIT 1
```

No line means the user has no record: the org default applies. Every box ticked while no run is
in progress means a bypass left on (Usage tab, section 6).

## 6. After a run: what is left

History rows left for anonymized fields (here on Account; for Contact use `ContactHistory`, for a
custom object `<Object>__History`):

```sql
SELECT Field, COUNT(Id) historyRows
FROM AccountHistory
WHERE Field IN ('FirstName', 'LastName', 'PersonEmail')
GROUP BY Field
```

Files still linked to a record:

```sql
SELECT ContentDocumentId, ContentDocument.Title, ContentDocument.FileType
FROM ContentDocumentLink
WHERE LinkedEntityId = '<record Id>'
```

The same for the two other kinds of files the tool deletes:

```sql
SELECT Id, Name FROM Attachment WHERE ParentId = '<record Id>'
```

```sql
SELECT Id, DocumentName FROM ServiceReport WHERE ParentId = '<record Id>'
```

Records the run may have missed: the least recently modified ones of a population. A record the
run changed has a recent `LastModifiedDate`, so the oldest ones are the first to look at (here
patients and their e-mail):

```sql
SELECT Id, PersonEmail, LastModifiedDate
FROM Account
WHERE RecordType.DeveloperName = 'ACCCO_Patient'
ORDER BY LastModifiedDate ASC
LIMIT 20
```

Filtering on the value itself (for example `PersonEmail LIKE 'sf_sap+%'`) does not work where the
field is encrypted, as `PersonEmail` is in some orgs.

## 7. Configuration in force

Active field rules, as the run will read them:

```sql
SELECT DeveloperName, TEKCO_ObjectApiName__c, TEKCO_FieldApiName__c, TEKCO_PatternType__c,
       TEKCO_RecordTypeDeveloperName__c, TEKCO_DeleteHistory__c, TEKCO_AdditionalFilter__c
FROM TEKCO_AnonymizationFieldConfig__mdt
WHERE TEKCO_IsActive__c = true
ORDER BY TEKCO_ObjectApiName__c, DeveloperName
```

`SSN_UNIQUE` counters, one row per brand:

```sql
SELECT Name, TEKCO_NextValue__c FROM TEKCO_AnonymizationSequence__c ORDER BY Name
```
