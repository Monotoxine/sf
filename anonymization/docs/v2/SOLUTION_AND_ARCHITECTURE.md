# Anonymization - Solution and Architecture

How the tool is built and where to change it. For deploying it see [`DEPLOYMENT.md`](DEPLOYMENT.md),
for using it [`USAGE.md`](USAGE.md), for the rules and patterns [`CONFIGURATION.md`](CONFIGURATION.md),
for an org outside the TEKCO schema [`DEPLOYMENT_NON_STANDARD_ORG.md`](DEPLOYMENT_NON_STANDARD_ORG.md).

---

## 1. In short

The tool replaces personal data in a sandbox. What to anonymize, and how, lives in Custom
Metadata: adding a field is a metadata change, not a code change.

There are two ways to choose the records, and they share everything else:

| Mode | Scope | Typical use |
|---|---|---|
| **By Criteria** | brands, objects, record types | full sweep after a sandbox refresh |
| **By ID** | pasted record IDs or external IDs, plus their configured children | a targeted request, a data migration follow-up |

Only the way the records are found differs. Loading the rules, planning the steps, the bypass,
the audit log and the batches are one code path.

---

## 2. Components

### 2.1 Apex

| Layer | Class | Owns |
|---|---|---|
| Controller | `TEKCO_AnonymizationController` | By Criteria endpoints. Checks the permission, then delegates. |
| | `TEKCO_AnonymizationByIdController` | By ID endpoints. Same, plus shaping the result for the page. |
| Service | `TEKCO_AnonymizationLaunchService` | Turning a scope into a running chain: `launchByCriteria`, `launchByIds`, both ending in `launch`. |
| | `TEKCO_AnonymizationByIdScopeService` | By ID scope: parsing IDs, resolving external IDs, walking parent to child links, listing brands. |
| | `TEKCO_AnonymizationPreviewService` | Scope counts and the before/after sample. Never writes. |
| | `TEKCO_AnonymizationExecuteService` | Applying the patterns to records and saving them. |
| | `TEKCO_AnonymizationPatternService` | One algorithm per pattern type. |
| | `TEKCO_AnonymizationBypassService` | Raising, saving and restoring the automation bypass. |
| | `TEKCO_AnonymizationAuditService` | The audit log: open, update, close, read. |
| | `TEKCO_ContentDocumentDeleteService` | Deleting files: ServiceReport, then ContentDocument, then Attachment. |
| | `TEKCO_FieldHistoryDeleteService` | Deleting field history rows. |
| Selector | `TEKCO_AnonymizationConfigSelector` | Every Custom Metadata query (cached per transaction), and every rule helper: record types of a rule, exclusions, config key. |
| Query | `TEKCO_AnonymizationScopeQueryBuilder` | Every SOQL condition: brand, record types, additional filters, By ID, children, history, counts, samples. |
| Guard | `TEKCO_AnonymizationGuard` | Everything the tool refuses, and Check Configuration. |
| Org | `TEKCO_AnonymizationOrgConfigService` | Per org settings and schema: domain, brands, bypass, record country field, describe helpers. |
| Orchestration | `TEKCO_AnonymizationRunContext` | State shared by all batches of one run, and the remaining steps. |
| | `TEKCO_AnonymizationChainRunner` | Starting the next step, ending a run, closing abandoned runs. |
| Batch | `TEKCO_AnonymizationFieldBatch` | Field anonymization of one object. |
| | `TEKCO_ContentDocumentBatch` | File deletion for one rule. |
| | `TEKCO_FieldHistoryBatch` | History deletion for one object. |
| Entry | `TEKCO_AnonymizationScheduler` | Scheduled run after a refresh. |

21 classes, 17 test classes and a shared test data factory.

### 2.2 Page

One LWC, `tekcoDataAnonymizationAdmin`, with the By Criteria and By ID tabs. It holds no
business rule: the config key, the record types of each field and whether a rule deletes files
all come from the server. Preview Scope sends one count request per object, in parallel, so a
slow object does not hold up the others.

### 2.3 Data

| Object | Holds |
|---|---|
| `TEKCO_AnonymizationPattern__mdt` | One record per pattern: regex, base email, SSN length, external ID field. |
| `TEKCO_AnonymizationFieldConfig__mdt` | One record per field rule: object, field, pattern, record types, filter, parent lookup, history. |
| `TEKCO_AnonymizationOrgConfig__mdt` | Settings of an org outside the TEKCO schema (Portugal), keyed on the domain prefix. |
| `TEKCO_AnonymizationSequence__c` | Next `SSN_UNIQUE` number per brand. |
| `TEKCO_AnonymizationAuditLog__c` | One record per run: mode, scope, counts, errors, bypass snapshot. |

Field meanings are in [`CONFIGURATION.md`](CONFIGURATION.md).

---

## 3. How a run works

1. **Launch.** The controller checks the `TEKCO_AnonymizeData` permission. The launch service
   asks the guard (sandbox, no run in progress, objects and size), loads the rules, removes the
   unticked ones and builds the step plan.
2. **Bypass and log.** The launcher's bypass values are saved on a new audit log, then the
   bypass is raised.
3. **Chain.** `ChainRunner.startNext()` takes the next step and starts its batch:

   ```
   FIELD:Account   FIELD:Contact   CD:Case_ContentDocument   HISTORY:Account
   ```

   Each batch `finish()` adds its counts to the context and calls `startNext()` again.
4. **End.** When no step is left, the bypass is restored and the log is closed.

**The order matters.** Changing a tracked field creates a history row holding the old value.
History steps run last, so they delete those rows too. Do not reorder or parallelize the steps.

**Batch sizes:** fields 200, files 500 (By Criteria) or 100 (By ID), history 2000. Files use
less in By ID because one parent can own hundreds of files and a chunk must stay under the
10 000 row DML limit.

**State between chunks:** batches only carry light values (names, IDs, counters). Custom
Metadata records are never kept in batch state; each chunk reloads them through the selector
cache.

---

## 4. How the scope is built

All of this is in `TEKCO_AnonymizationScopeQueryBuilder`, and the run, the count and the
sample call the same functions. That is why the preview shows what the run will do.

**Brand.** For each object, the first that applies:

| Kind | When |
|---|---|
| `BRAND` | the object reaches `TEKCO_Brand__c`, on itself or through a lookup |
| `COUNTRY` | it has the record country field (`TEKCO_RecordCountryField__c` on the org config, default `TEKCO_Country__c`); brands are turned into countries |
| `CASE_BRAND` | EmailMessage: the brand of its parent Case |
| `NONE` | no way to filter; the page says so under the brands |

**Record types.** A rule lists its record types (comma separated) or none, meaning all.

- Nothing selected: if every rule of the object names record types, the run reads only those;
  otherwise it reads all records.
- Something selected: the run reads the selected record types that the rules cover. A rule with
  no record type covers every one.
- The selection names no record type of this object: same as nothing selected.

Then, record by record, only the rules that apply to its record type are used.

**Additional filter.** An object's filter is the OR of the filters of its kept rules. A kept
rule with no filter removes the filter for the whole object. Unticking a rule can only narrow
the scope.

**By ID.** The pasted IDs, or the records found by external ID, plus the children reached
through each rule's parent lookup. Limited to 50 000 records.

---

## 5. Safety

| Rule | Where |
|---|---|
| Sandbox only, checked at launch and again in every batch `start()`; if it fails, the log is closed and the bypass restored | `Guard.assertIsSandbox`, `ChainRunner.assertSandboxOrClose` |
| One run at a time. Two runs would overwrite each other's bypass snapshot and leave automation off | `Guard.assertNoRunInProgress` |
| A run whose job died or was aborted does not block the tool. Restore bypass, or the next launch, restores its bypass and closes it as Aborted or Failed | `Guard.abandonedRuns`, `ChainRunner.recoverAbandonedRuns` |
| Object and field names are checked before any dynamic SOQL | `Guard.requireConfiguredObject(s)`, `requireFieldOnObject` |
| Check Configuration finds missing objects or fields, inactive patterns, broken filters and parent lookups before a run | `Guard.validateConfiguration` |
| The sample never writes: 1 record by default, 20 at most | `PreviewService` |
| Batches and preview run `without sharing`, so no record is skipped silently. Access is controlled by the custom permission on every endpoint | controllers |

**Limits kept in memory:** 200 characters per error, 50 errors per batch, 200 per run, 50 000
records per By ID run.

**Patterns:** constant regexes and values are computed once per transaction, because the
pattern code runs once per field and per record.

---

## 6. Where to make a change

| I want to | Change |
|---|---|
| Anonymize a new field | Add a field config record, run Check Configuration. No code. See [`CONFIGURATION.md`](CONFIGURATION.md) section 4. |
| Add a pattern type | A pattern record, plus its algorithm in `TEKCO_AnonymizationPatternService` if it is not a regex |
| Change what a run reads (brand, record type, filter) | `TEKCO_AnonymizationScopeQueryBuilder`. Run, count and sample follow. |
| Support a new org schema | An org config record; code only if the brand model differs. See [`DEPLOYMENT_NON_STANDARD_ORG.md`](DEPLOYMENT_NON_STANDARD_ORG.md). |
| Refuse something new | `TEKCO_AnonymizationGuard` |
| Change the step order or add a step | `TEKCO_AnonymizationLaunchService` (plan) and `TEKCO_AnonymizationChainRunner` (start) |
| Change a page label or layout | `tekcoDataAnonymizationAdmin` |
| Run it on a schedule | `TEKCO_AnonymizationScheduler`, see [`USAGE.md`](USAGE.md) section 7 |

**Rules to keep:**

- One owner per responsibility: look for the existing function before writing one.
- Run, count and sample must keep calling the same scope functions.
- No Custom Metadata record in batch state.
- New metadata goes into `manifest/package-architecture-v2.xml` (and the Portugal or AMER
  manifest when relevant); removed metadata into the v2 destructive manifest.
- Deploy, then run every `*Test.cls`.

---

## 7. Known limitations

Listed in [`USAGE.md`](USAGE.md) section 9: no resume after a failure, errors past 200 not
listed, only configured fields are anonymized, Asset files cannot be deleted, file deletion can
stop at the DML limit.

Two that matter for maintenance:

- **Two different filters on one object** are not checked record by record: the run reads both
  and applies every rule of the object to all of them. Check Configuration reports it when the
  rules behind the filters differ.
- **An aborted job** leaves the bypass raised until Restore bypass or the next launch.
