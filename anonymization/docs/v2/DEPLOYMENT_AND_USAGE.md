# Data Anonymization — Deployment and Usage

Standard TEKCO org. For an org that departs from the TEKCO schema conventions, read
[`DEPLOYMENT_NON_STANDARD_ORG.md`](DEPLOYMENT_NON_STANDARD_ORG.md) instead of sections 1
to 5 below. For how the tool is built, see
[`SOLUTION_AND_ARCHITECTURE.md`](SOLUTION_AND_ARCHITECTURE.md).

---

## At a glance

| # | Step | Frequency |
|---|---|---|
| **1** | [Prerequisites](#1-prerequisites) | Once, re-checked after each refresh |
| **2** | [Deploy the package](#2-deploying-the-package) | Each deployment |
| **3** | [Post-deployment steps](#3-post-deployment-steps) | Each deployment |
| **4** | [Sandbox refresh checklist](#4-sandbox-refresh-checklist) | After every refresh |
| **5** | [Access the interface](#5-accessing-the-interface) | Each deployment |

Sections 6 onwards are the working guide: checking the configuration, previewing, launching,
monitoring, scheduling, configuring rules, and the By ID tab.

---

# Part 1 — Deployment

## 1. Prerequisites

### The org must be a sandbox

Every entry point calls `TEKCO_AnonymizationOrgConfigService.assertIsSandbox()`, and every
batch re-checks it at `start()`. Deploying to production is harmless — nothing can be
launched there.

### Enable Field History Deletion

Deleting field history requires a Salesforce permission that is **not enabled by default**.
Without it, history records are silently left in place even where `TEKCO_DeleteHistory__c`
is checked.

1. **Setup → User Interface** → check **Enable "Delete Field History" User Permission** → Save.
2. **Setup → Permission Sets → TEKCO Anonymization Admin → System Permissions** → enable
   **Delete Field History** → Save.

> Both steps must be repeated after each sandbox refresh.

### The org must have free data storage

A run begins by inserting an audit log record. At 100% data storage that insert fails with
`STORAGE_LIMIT_EXCEEDED`; the launch service restores the bypass and rethrows, so the run
never starts. Free space with a Bulk API **hard delete** — an ordinary delete frees nothing
until the recycle bin is emptied. Anonymization cannot free storage itself: it performs
updates, not deletes.

### No run may be in flight during a deployment

A chained run holds a serialized `Database.Stateful` instance. Deploying over — or deleting —
a class that instance points at kills the run mid-chain, with the bypass left raised and the
audit log stuck on `Running`. Check first:

```apex
SELECT Id, Status, ApexClass.Name, CreatedDate FROM AsyncApexJob
WHERE Status IN ('Queued','Processing','Preparing','Holding') AND ApexClass.Name LIKE 'TEKCO_%'
```

---

## 2. Deploying the package

There are two manifests, and which one you need depends on what the org already has.

### 2.1 Full deployment — a new org, or one being brought up to date

```bash
sf project deploy start --manifest anonymization/manifest/package.xml --target-org <alias>
```

`package.xml` is the source of truth for what the package contains — 35 Apex classes
(20 production, 15 test), the LWC bundle, the five objects with their fields, the custom
permission, the permission set, the tab, and every Custom Metadata record. Read the manifest
rather than a list in a document: a list here would go stale, and one already did.

### 2.2 Upgrading an org that carries an earlier version

`destructiveChanges-architecture-v2.xml` lists what the first version installed that version 2
no longer has: the five classes merged into the single v2 chain (`TEKCO_AnonymizationBatch`,
`TEKCO_AnonymizationByIdBatch`, `TEKCO_ContentDocumentByIdBatch`, `TEKCO_FieldHistoryByIdBatch`,
`TEKCO_AnonymizationBatchUtils`) and three dropped fields (`TEKCO_FieldsAnonymized__c`,
`TEKCO_ParentRecordTypeDeveloperName__c`, `TEKCO_BypassEnabled__c`). It was checked against EmeaUAT,
which carries that first version. It also removes seven field configs found in AmerUAT:
- the five `Contact_Patient_*` rules (Email, FirstName, LastName, MailingStreet,
  SocialSecurityNumber), which repeat the patient Account rules on the same person, and whose
  `SSN_SEQUENTIAL` would overwrite `SSN_UNIQUE`;
- `SAMCO_PrescriberPreferences_Email` and `_Mobile`, which name an object that does not exist
  (`SAMCO_PrescriberPreference_Email` and `_Mobile` replace them).

The first version's other field configs and patterns all exist in version 2 under the same names,
so the package overwrites them. The `Run_Team_Tools` app is left alone: the first version only
added its tab to it. Deploy it with the package, in one deployment:

```bash
sf project deploy start \
    --manifest anonymization/manifest/package-architecture-v2.xml \
    --post-destructive-changes anonymization/manifest/destructiveChanges-architecture-v2.xml \
    --ignore-warnings --dry-run --target-org <alias>
```

Drop `--dry-run` once it passes.

> **`--ignore-warnings` is required.** No org carries every earlier version, and a component the
> org does not have otherwise fails the whole deployment. With the flag it is skipped.

> **`--post-destructive-changes`, not `--pre-`.** The replacements must exist before the old
> components go, or the deployment fails on classes that still reference them.

> **Check that no run is in flight first** (see the query at the top of the manifest): redeploying
> a class a chained run points at kills that run.

---

### 2.3 An org already on v2: the AmerUAT fixes only

`package-v2-amer-fixes.xml` holds what changed after AmerUAT's first v2 run, so an org that already
has v2 needs only that, not the whole package. Every component in it is also in
`package-architecture-v2.xml`.

| Change | What it fixes |
|---|---|
| `SSN_UNIQUE` pattern, used by the patient and individual SSN configs: digits only, the original length, numbered per brand (`TEKCO_AnonymizationSequence__c`) | `SSN_SEQUENTIAL` gave every patient the same SSN, so a duplicate rule on the SSN blocked the update; the first `SSN_UNIQUE` (`ANON` + Id) broke Brazil's 11-digit validation rule on every later save |
| `ADDRESS_STREET_RANDOM` derives the street number from the record Id | the number moved on every pass and every run |
| The four `Contact_*` configs: no record type, `IsPersonAccount = false` | person-account Contacts were anonymized twice, once through their Account |
| By ID applies the child configs' additional filter | By ID picked up person-account Contacts despite that filter |
| `EMAIL_MESSAGE_DELETE` pattern, used by `Case_EmailMessage` | updating a draft whose From address is no longer valid in the sandbox is refused |
| `(No brand)` brand option | a run filtered by brands never reached the records with no brand |
| The six `User_*` configs exclude `%airliquide.com%`, not `%airliquide.com` | in a sandbox, internal e-mails end in `.invalid`, so the old filter excluded none |
| `TEKCO_BypassSnapshot__c` on the audit log; each launch repairs aborted runs | an abort left the launcher's bypass raised, and every later run kept it raised |
| `Case_EmailMessage` no longer asks for history deletion | EmailMessage has no field history: every run logged *"Field history not enabled for object, skipped: EmailMessage"* |
| `Case_ContentDocument` covers every Case, no record type, and no longer asks for history deletion | it was limited to CarePlan, whose Cases carry no file in AmerUAT or EmeaUAT; the files sit on CASCO_Case, Prescriber, IntakeRequest and CareGap Cases. A file rule has no field history |
| `Case_EmailMessage` filters `ParentId != null` | a run with no brand, or with `(No brand)`, also deleted the emails with no Case, such as the 111,455 Questionnaire Center reminders linked straight to patient Accounts in AmerUAT |

Deploy it with the destructive manifest, which removes the `Contact_Patient_*` and
`SAMCO_PrescriberPreferences_*` configs:

```bash
sf project deploy start     --manifest anonymization/manifest/package-v2-amer-fixes.xml     --post-destructive-changes anonymization/manifest/destructiveChanges-architecture-v2.xml     --ignore-warnings --test-level NoTestRun --target-org <alias>
```

Components of the destructive manifest the org does not have are skipped.

---

> **The delta is not small, and it cannot be.** A first attempt listed only the components
> the architectural commits touched and failed with 17 errors, all cascading from a method
> the org had never received. Closing the dependency graph pulls in the whole class set.
> `package-architecture.xml` deliberately excludes the CustomMetadata **records**, so an
> org's own field configs and patterns are left untouched.

---

## 3. Post-deployment steps

### Step 1 — Assign the permission set

Grant **TEKCO Anonymization Admin** to every user who needs the tool
(**Setup → Users → Permission Set Assignments**). It carries the `TEKCO_AnonymizeData`
custom permission, without which the interface does not render at all.

### Step 2 — Add the tab to the navigation app

**Setup → App Manager** → edit the Lightning app (e.g. **Run Teams Tools**) →
**Navigation Items** → add **TEKCO Data Anonymization** → Save.

### Step 3 — Enable Delete Field History

Both halves, per section 1.

### Step 4 — Check the configuration

Open the tool and click **Check Configuration** (section 6). This is the fastest proof the
deployment landed coherently, and it is the only thing that will tell you about a field
config naming an object or field that does not exist here.

---

## 4. Sandbox refresh checklist

After each refresh the org reverts to production state. Repeat:

- [ ] Redeploy: `sf project deploy start --manifest anonymization/manifest/package.xml --target-org <alias>`
- [ ] Reassign the **TEKCO Anonymization Admin** permission set.
- [ ] Re-enable **Delete Field History**, org level *and* permission set.
- [ ] Verify the tab appears in the navigation app.
- [ ] Click **Check Configuration** — it must come back clean.
- [ ] Run **Preview Scope**, and look at a **before/after sample** for at least one object,
      before launching anything.

---

## 5. Accessing the interface

The tool lives on the **TEKCO Data Anonymization** tab.

> **Prerequisite:** the **TEKCO Anonymize Data** custom permission. The LWC reads it directly
> (`@salesforce/customPermission/TEKCO_AnonymizeData`); without it the interface shows a red
> banner and nothing else. Every `@AuraEnabled` endpoint re-checks it server-side — read-only
> ones included, because they read PII across arbitrary objects.

Two tabs:

- **By Criteria** — anonymization by brand, object and record type
- **By ID (DataMig)** — targeted anonymization from an explicit list of record IDs or
  external IDs

Both reach the same engine. They differ only in how the set of records is resolved.

---

# Part 2 — Running the tool

## 6. Checking the configuration

**Check Configuration** is the first button on the By Criteria tab, and it is the one to press
after any change to the Custom Metadata.

It reports four things, each of which is **silently tolerated at run time** — the affected
field simply keeps its PII, the run still finishes `Success`, and nothing anywhere says so:

| Finding | What happens without the check |
|---|---|
| An object API name that does not exist in this org | Every config on that object is skipped at batch start |
| A field API name that does not exist on its object | That config is skipped |
| A pattern type with no active `TEKCO_AnonymizationPattern__mdt` record | Falls through to the `REGEX` default; with no regex configured the value is returned unchanged |
| A `TEKCO_AdditionalFilter__c` that will not parse | The step fails hours into the run, not at launch. The finding names the **configuration record**, not just the object: `Contact` carries five rules sharing one filter and `User` six, so the object alone would not say which record to open |
| Two different filters on one object whose rules do different things | Every rule is applied to the union of both, because a filter cannot be re-checked record by record — see §13.3.1 |

A clean configuration shows a green banner. Findings show as a warning list, one line each,
naming the config's DeveloperName so it can be found in Setup.

> **What it does not catch:** a filter that is syntactically valid but functionally wrong
> narrows the scope in silence, and a pattern that resolves but transforms the wrong way looks
> identical to a correct one. Only the before/after sample reveals those.

---

## 7. Choosing the scope *(By Criteria)*

### Brands

Restricts processing to records belonging to specific brands. Move brands from **Available**
to **Selected**, or use **Select All**. Each brand shows its API name after its label, e.g.
`Prairie Oxygen Ltd. (CA_POX)`, so typing `CA_` lists the Canadian brands; the audit log records
the API names. **No brand selected means no brand restriction** —
every record is in scope.

> Objects with no `TEKCO_Brand__c` field but with `TEKCO_Country__c` are filtered by country
> instead, derived from the selected brands through `TEKCO_CountryBrandSetting__mdt` (standard
> orgs) or through the brand object (orgs configured with `TEKCO_BrandObjectApiName__c`).

**`(No brand)`**, first in the list, selects the records whose brand is empty: `TEKCO_Brand__c`,
the brand lookup in a brand-object org, or `TEKCO_Country__c` on an object filtered by country.
Alone, it reaches only those records; with brands, the records of those brands and the records
with none. A run filtered by brands never reaches a record with no brand otherwise: in AmerUAT,
29,253 prescribers and 231,974 Cases have none. An object with no brand field at all is
processed in full, whatever the selection, as for any brand.

### Objects

Only objects with at least one active field config appear. **No object selected means all
configured objects.** Changing the selection refreshes the Record Types list.

### Record Types

Appears only when the selected objects have Record-Type-specific configs. Empty means all
record types.

---

## 8. Previewing

### 8.1 Scope preview — how many records

**Preview Scope** counts the records in scope per object, applying the brand and Record Type
filters, and loads the list of fields that would be modified.

> Objects whose only configured action is file deletion carry a dark badge. Their count is
> the number of **parent records that have linked files**, not the number of files.

### 8.2 Before/after sample — what the values become

Pick an object in **Object to sample** and click **Show sample**.

The tool reads **one record**, applies the patterns in memory, and shows a table of
`Record · Field · Pattern · Before · After` — one row per field the run would change. **Nothing is
written — the sample performs no DML at all.** It runs the same `applyPatternsTo()` the batch
runs, so what it shows is what the run will do.

One record is deliberate: the panel already renders a row per field, so a single case read
vertically is the useful unit. Twenty is the hard server-side ceiling, whatever is asked for.

> **This is the only defence against a pattern that is configured, active, resolvable — and
> functionally wrong.** It exists because of a real incident: a misconfigured pattern produced
> a run reported as `Success` with the targeted e-mail addresses left intact, and nothing
> revealed it until the data had already gone elsewhere. Look at the sample before every
> launch on a configuration you have not run before.

---

## 9. Reviewing the fields

The **Fields to Anonymize** table lists every field that would be modified, grouped by object.
Use **Filter by field** and **Record Type** to narrow a long list.

| Column | Meaning |
|---|---|
| **Run** | Uncheck to exclude the rule **from this run only**. The config is not modified. |
| **Rule** | Label of the configuration record behind the row. This is its identity — two rules can agree on object, field and record type and still be different records. It is also what a *Check Configuration* finding names, so a finding maps straight to a row. |
| **Field** | API name of the field. |
| **Pattern** | Algorithm applied. |
| **Record Type** | Record Types this rule covers — a **list** when it covers several, e.g. `ACCCO_IndividualPerson, ACCCO_Patient`. Empty = every record type. |
| **Scope** | The rule's `TEKCO_AdditionalFilter__c`, when it has one — the extra condition restricting it to part of the object. In By ID, it applies to the children found through a parent, not to the IDs you paste, so the By ID table shows **Rule** but no **Scope**. |
| **Del. History** | Checked = the field's change history is deleted after anonymization. Uncheck for this run only. |
| **Description** | Functional description carried by the pattern record. |

**Run: Select All / Deselect All** and **Del. History: Select All / Deselect All** act in bulk.
**Del. History: Select All** only restores history deletion for fields originally configured
with `TEKCO_DeleteHistory__c = true`; it never enables it for a field that was not configured
for it.

> Unticking a rule excludes it by the configuration's **DeveloperName**, sent by the server and
> echoed back unchanged. Two rules on the same object and field are therefore excluded
> independently — which is exactly what the **Scope** column lets you tell apart. See the
> configuration model in [`SOLUTION_AND_ARCHITECTURE.md`](SOLUTION_AND_ARCHITECTURE.md).

---

## 10. Launching

Click the red **Launch Anonymization**. A confirmation dialog summarizes brands, objects,
record types, excluded fields and fields whose history will be kept.

> **WARNING: this operation is irreversible.** Data is permanently overwritten and cannot be
> restored from this tool.

### Only one run at a time

A launch is **refused** while another run is genuinely in flight, with a message naming the
run, who started it and when:

> *An anonymization run is already in progress (AL-000123, started by … on …). Two runs at
> once would leave the automation bypass in an inconsistent state. Wait for it to finish.*

This is not tidiness. The bypass service snapshots the **current** state of the hierarchy
setting as the "original" one. A second run started while the first is up records `true` as
the original and, when it ends, restores `true` — leaving automation disabled for that user
with nothing left to switch it back. The reverse ordering is as bad: the first run to finish
restores `false`, and the second carries on writing PII with every trigger and outbound sync
firing.

The check is org-wide, and it corroborates each `Running` audit log against the real
`AsyncApexJob` status. A log left behind by a job that died without reaching `finish()` is
recognised as stale and does not lock the tool out. A log inserted seconds ago whose batch has
not been enqueued yet is treated as live for **5 minutes**, then as stale.

### Automation bypass

Immediately before the first batch starts, every boolean flag on the bypass hierarchy custom
setting is set to `true` **for the launching user**, suppressing triggers, flows, validation
rules and outbound synchronization for the whole chain. The original values are captured first
and restored when the last step completes, successfully or not.

The bypass is raised **after** the "nothing to do" check, so a launch that resolves to an empty
scope never touches it. If the audit-log insert or the first `executeBatch` fails — storage
limit, for instance — the bypass is restored before the error is rethrown.

> In an org whose `TEKCO_AnonymizationOrgConfig__mdt` record leaves
> `TEKCO_BypassObjectApiName__c` blank (the Portugal / ALH case), the tool never touches the
> bypass at all.

---

## 11. Monitoring

Processing runs in the background. The interface refreshes every 5 seconds while a run is in
progress; **↺** forces a refresh.

The **Recent Runs** table shows the last 20 runs of that tab. The two tabs are separated by
`TEKCO_AnonymizationAuditLog__c.TEKCO_RunMode__c` — `BY_CRITERIA` or `BY_ID`. Logs written
before that field existed have it blank, and the queries fall back to the old discriminant
(a `LIKE 'BY_ID%'` on the brand-filter label) for those only.

| Column | Meaning |
|---|---|
| **Log #** | Audit log record name. |
| **Object(s)** | Objects processed. |
| **Brands** | Brand filter, or `BY_ID (N record(s))`. |
| **Status** | `Running`, `Success`, `Partial`, `Failed`, `Aborted`, `Refused`. |
| **Processed** | Source records whose values actually changed. |
| **Failed** | Records that errored. |
| **By** | User who launched. |
| **Started** | Start date and time. |

| Status | Meaning |
|---|---|
| `Running` | At least one step is still in progress. |
| `Success` | Everything processed, no errors. |
| `Partial` | Completed, some records failed — read the error column. |
| `Failed` | A chain-level error stopped execution, or its job failed or vanished without reaching `finish()` (set by the next launch). |
| `Aborted` | Its job was aborted by hand. Set by the next launch: until then the log reads `Running`. |
| `Refused` | A scheduled launch the guard refused, e.g. while another run was in progress. |

**How Processed is counted:** a record counts only when at least one field value actually
changed. Records already anonymized, matching no rule, or with all target fields blank are not
counted. File and history deletions have their own counters.

**Error detail is bounded.** Messages are truncated to 200 characters, each step captures at
most 50 errors, and a run accumulates at most 200. The counters stay exact past those ceilings;
the individual identities do not.

### ⚠️ Aborting a run leaves the bypass raised until the next launch

**Read this before aborting a job from Setup → Apex Jobs.**

Launching switches **every** bypass checkbox to `true` for **the user who launched the run**.
The original values are captured first, stored on the run's audit log
(`TEKCO_BypassSnapshot__c`), and put back automatically when the chain finishes — successfully
or with errors.

**That restore only happens in the batch's `finish()` method.** Aborting from
**Setup → Apex Jobs → Abort** skips `finish()`, so **the bypass flags stay on** and the log stays
on `Running`.

**The next launch repairs it.** Before raising its own bypass, every launch looks for `Running`
logs whose job has ended (aborted, failed, or gone), restores the bypass values each one
recorded — the most recent first, so the oldest values win — and closes it with a message saying
so: `Aborted` when the job was aborted, `Failed` when it failed or no longer exists. The message
comes first in the error column; the errors the run had already recorded are kept after it. This works whoever launches next: the snapshot names whose bypass it is.

**Or repair it straight away**: while a run shows `Running`, **Recent Runs** shows a
**Restore bypass** button, in both tabs. It does the same as the next launch, without starting a
run: runs still in progress are left alone, and a toast says how many were closed.

**Until then the flags stay on.** They are scoped to the user, not to the batch: every action
of that user in the sandbox — record edits, data loads, other tooling — runs with all automation
bypassed. In AmerUAT, an abort on 03/12 left *AL Process Automation* with every flag on, and
before this fix each later run captured that state and put it back.

A run launched before `TEKCO_BypassSnapshot__c` existed has nothing recorded: the next launch
closes it as `Aborted` or `Failed`, says its bypass state is unknown, and the flags must be put
back by hand.

**To restore them by hand:**

1. **Setup → Custom Settings → TEKCO Bypass Settings → Manage**.
2. Find the record owned by **your user**.
3. Either uncheck every box to match what it was before the run, or **delete the user-level
   record** entirely if you did not have one before — the hierarchy then falls back to the org
   default.
4. Confirm by editing a record that should fire a trigger, and check that it does.

**Preferred alternative:** let the chain finish. Anonymization is idempotent for every pattern
— a field is only written when the anonymized value differs from the current one — so a run
that completes with errors is safe, and re-launching afterwards
processes only what remains. Abort only when you genuinely must stop now, and launch again, or
clear the flags by hand, straight afterwards.

---

## 12. Scheduling a run

`TEKCO_AnonymizationScheduler` wires the tool into a post-refresh routine.

```apex
System.schedule('TEKCO Anonymization', '0 0 2 * * ?', new TEKCO_AnonymizationScheduler());
```

Scope: **every configured object, every brand, every record type** — what the interface does
when nothing is narrowed. To try a schedule on test records first, narrow it (record types,
objects, brands; null or empty means every one):

```apex
System.schedule('TEKCO Anonymization test', '0 0 2 * * ?', new TEKCO_AnonymizationScheduler(
    new List<String>{ 'ACCCO_Patient' }, new List<String>{ 'Account' }, null));
```

No guard is bypassed: the sandbox check, the custom permission of the scheduling user, and the
concurrency refusal all still apply. A scheduled run is a run like any other.

> **What you give up:** nobody looks at the before/after sample first. Schedule this only
> against a configuration that has been verified interactively at least once, and re-verify it
> after any change to the field configs or patterns.

A refusal — production org, missing permission, another run in flight — is written to the audit
log with status **Refused** and the reason, and shows in Recent Runs.

**Schedule it once.** Two schedules firing at the same instant both start before either has
written its Running audit log, so the concurrency check lets both through, and two runs at once
can leave the automation bypass in the wrong state. The scheduler guards against it: before
launching, each scheduled run locks the org-wide row of the bypass setting named in the org config (`TEKCO_BypassSettings__c` in a TEKCO org), so a second one
waits until the first has committed its Running log, then is refused by the concurrency check and
records a Refused log naming the run in progress. Check Setup → Scheduled Jobs for duplicates
anyway. Launches from the interface do not take this lock.

---

# Part 3 — Configuration

## 13. Anonymization rules

Behaviour is driven entirely by Custom Metadata, from **Setup → Custom Metadata Types**.
**No code deployment is required to add or change a rule.**

### 13.1 Patterns — `TEKCO_AnonymizationPattern__mdt`

| Developer Name | Behaviour |
|---|---|
| `NAME_FIRST_LETTER` | First letter, then external ID → functional ID → Salesforce Id. `Jean Dupont` → `J0035g00000XyZAA` |
| `NAME_FIRST_LETTER_SFID` | First letter + Salesforce Id (forced). |
| `EMAIL_PLUS_EXTERNALID` | `base+externalId@domain`. |
| `EMAIL_PLUS_EXTERNALID_SUBDOMAIN` | Idem, with the sandbox subdomain appended. |
| `EMAIL_PLUS_SFID` | `base+recordId@domain`. |
| `EMAIL_PLUS_SFID_SUBDOMAIN` | Idem, with the sandbox subdomain appended. |
| `PHONE_MASK` | Keeps the first 4 characters, zeroes the rest. |
| `SSN_SEQUENTIAL` | Sequential digits of the same length as the source. Every record gets the same value, so a duplicate rule on the SSN blocks it. |
| `SSN_UNIQUE` | The next number of the record's brand, zero-padded to the original length: an 11-character SSN becomes e.g. `00000001234`. Digits only, unique within a brand. Each run gives new numbers. When `TEKCO_SsnLength__c` is set on the pattern record, every value takes that length instead: set it to 11 before a Brazil run whose SSNs still hold the earlier `ANON` + Id format (19 characters), and empty it afterwards. The TEKCO patient and individual SSN rules use it. See *SSN rules in the orgs* below. |
| `ADDRESS_STREET_RANDOM` | Replaces the first number with one from 1 to 999 derived from the record's Id, e.g. `12 rue de la Paix` → `347 rue de la Paix`. The same record always gets the same number. |
| `LOREM_IPSUM` | Replaces the whole value with Lorem Ipsum. |
| `CLEAR` | Empties the field. |
| `ZERO_MASK` | Regex-driven masking. |
| `EMAIL_MESSAGE_LOREM` | EmailMessage: on a Draft, the configured field (`TextBody`) gets Lorem Ipsum; a non-Draft record is deleted. See the limits in section 15. |
| `EMAIL_MESSAGE_DELETE` | EmailMessage: the record is deleted, draft or sent. Deactivating the pattern record stops the deletion, as for any pattern. `Case_EmailMessage` uses it: updating a draft is refused (*"… is an invalid From email address"*) when its From address no longer matches a user or an org-wide address, which is the case in a refreshed sandbox, where every user e-mail ends in `.invalid`. |
| `DELETE_CONTENT_DOCUMENT` | Deletes the record's files. Handled by the file phase; no field change. |
| `KEEP` | Explicit no-op. Needs no pattern record. |

Anything that is not one of these names falls through to a `REGEX` default driven by
`TEKCO_RegexFind__c` / `TEKCO_RegexReplace__c` — which is how `ZERO_MASK` and any new
transformation work. **A name that is not recognised and carries no regex returns the value
unchanged, and the run still reports `Success`.** *Check Configuration* now reports this;
before it existed, nothing did.

**Pattern fields:**

| Field | Purpose |
|---|---|
| `TEKCO_Description__c` | Functional description shown in the interface. |
| `TEKCO_IsActive__c` | Must be checked for the pattern to be usable. |
| `TEKCO_BaseEmail__c` | Base address for `EMAIL_PLUS_*`. e.g. `sf_sap@airliquide.com.invalid` |
| `TEKCO_ExternalIdField__c` | Field used as the external identifier. |
| `TEKCO_SsnLength__c` | `SSN_UNIQUE`: when set, the length of every value, instead of the original one. `SSN_SEQUENTIAL`: target length when the source is blank. |
| `TEKCO_RegexFind__c` | Expression to match. Blank = replace the whole value. |
| `TEKCO_RegexReplace__c` | Replacement. Supports capture groups `$1`, `$2`. |

### 13.2 Two traps worth knowing

**`TEKCO_BaseEmail__c` must stay filled on every `EMAIL_PLUS_*` pattern.** Blank, the base
falls back to the record's *current* value: the pattern then appends instead of replacing, a
second run yields `base+ID+ID@…`, a third adds another, and eventually the field length is
exceeded and the DML fails. *Check Configuration* warns about this.

Every pattern is idempotent: a second run computes the same values and writes nothing, which is
what makes re-launching after a failure safe.

### 13.3 Field rules — `TEKCO_AnonymizationFieldConfig__mdt`

**Required:**

| Field | Purpose |
|---|---|
| `TEKCO_ObjectApiName__c` | Target object. |
| `TEKCO_FieldApiName__c` | Field to anonymize. Blank is normal for `DELETE_CONTENT_DOCUMENT`. |
| `TEKCO_PatternType__c` | DeveloperName of the pattern. |
| `TEKCO_IsActive__c` | Must be checked. |

**Filtering:**

| Field | Purpose |
|---|---|
| `TEKCO_RecordTypeDeveloperName__c` | **Comma-separated list** of the Record Type developer names this rule covers — `ACCCO_IndividualPerson,ACCCO_Patient`. A single name is a list of one. Empty = every record type. |
| `TEKCO_AdditionalFilter__c` | SOQL condition restricting **this rule** to part of the object. Shown in the **Scope** column. Administrator-authored and concatenated as written — validated at launch, not sanitized. |

### 13.3.1 Record types and the additional filter answer different questions

Both narrow a rule's scope, and both are needed.

**The record type list** says *which populations*. It is re-checked record by record during the
run, because a record carries its own `RecordTypeId` — which is why one rule can cover
`Patient,Prescriber` while another on the same object covers `Hospital` only, and each is applied
to the right records.

**The additional filter** says *which subset*, for the objects where the record type does not
discriminate. The four `Contact_*` rules carry `IsPersonAccount = false`: they cover every Contact
whatever its record type, except those of person accounts, whose fields the patient and individual
Account rules already anonymize. Without it, a patient's name, e-mail and street would be
processed twice, once through the Account and once through its Contact. Same for `Address`,
whose populations are told apart by their parent account.

The trade-off to know: a filter is **not** re-checkable per record — it usually walks a
relationship, and Apex only sees the record itself. So if one object carried two different
filters whose rules did **different** things, every rule would be applied to the union of both.
*Check Configuration* reports that shape; no configuration in either org has it today, and
`Address` does not count — the same field and the same pattern sit behind both its filters, so
applying either rule to either population gives the same result.

> **Several rules on one object combine their filters with `OR`.** The object's scope is the
> union of the filters of the rules still ticked, so `Address.Street` — one rule filtered to
> `ACCCO_IndividualPerson`, another to `ACCCO_Patient` — reads both populations. A ticked rule
> carrying **no** filter means "no restriction" and lifts it for the whole object. Unticking a
> rule removes its term, which can only narrow the scope.

**Parent / child:**

| Field | Purpose |
|---|---|
| `TEKCO_ParentObjectApiName__c` | Parent object. Used as a filter in By Criteria, and to discover children in By ID. |
| `TEKCO_ParentLookupFieldApiName__c` | Lookup field on the child pointing at the parent (`AccountId`, not `Account`). |

**History:**

| Field | Purpose |
|---|---|
| `TEKCO_DeleteHistory__c` | Checked = the field's change history is deleted after anonymization. |

### 13.4 Adding a rule

1. **Setup → Custom Metadata Types → TEKCO Anonymization Field Config → Manage Records → New**.
2. Label (e.g. `Patient PersonEmail`) and DeveloperName (e.g. `Patient_PersonEmail`).
3. Object, field, pattern type, `TEKCO_IsActive__c`.
4. Optional: Record Type, `TEKCO_DeleteHistory__c`, additional filter.
5. Save, then click **Check Configuration**, then look at a **before/after sample** for that
   object. Those two steps are what stand between a typo and a run that reports `Success`
   while leaving the field untouched.

Unchecking `TEKCO_IsActive__c` removes a rule from the interface and from processing without
deleting it.

### 13.5 How a run is ordered

The launch service builds a list of compact step descriptors and the chain runner executes them
one at a time:

```
FIELD:Account   FIELD:Contact   CD:Case_ContentDocument   HISTORY:Account
```

Field anonymization for every object first, then file deletion, then history deletion.

**The order is a correctness requirement.** Anonymizing a tracked field *creates* a history row
holding the old value. The history step runs afterwards and builds its query at that moment,
which is what makes it capture those rows. Reordering or parallelizing would leave the replaced
PII sitting in the history table.

Chunk sizes: **200** records for field anonymization (heap — each record carries every selected
field), **500** for file deletion by criteria and **100** by ID, **2000** for history rows.

---

## 14. Using the By ID (DataMig) tab

For anonymizing specific records without a brand filter — the recommended approach after a data
migration.

### Step 1 — Resolution mode

**Resolution mode** chooses what you are pasting:

- **ID** — Salesforce record IDs. Types may be mixed in one paste.
- **External ID** — values of an external identifier. Pick the **Target object** and the
  **External ID field**; the field list comes from that org's
  `TEKCO_ExternalIdFields__c` configuration.

### Step 2 — Paste the identifiers

One per line, comma-separated, semicolon-separated, or mixed. A live count of parsed values is
shown under the box. A run is capped at **50 000 records**.

### Step 3 — Preview Scope

Resolves the full scope without starting anything:

1. Parses and groups the values by SObject type.
2. Validates each type against the active configuration.
3. Resolves children: for each parent, queries the objects linked through
   `TEKCO_ParentObjectApiName__c` / `TEKCO_ParentLookupFieldApiName__c`, with the child rules'
   `TEKCO_AdditionalFilter__c`, as By Criteria does. The Contacts of person accounts are not
   picked up by the Contact rules, for instance: the Account rules already cover them.

| Section | Content |
|---|---|
| **Direct objects** | Objects whose IDs you supplied, with counts |
| **Resolved children** | Objects reached through parent-child configuration, with counts and source (e.g. `via Account.AccountId`) |
| **Skipped IDs** | Values that could not be parsed, or whose type has no configuration |

> **Children are found from Accounts only.** Every child rule in the shipped configuration names
> `Account` as its parent. Paste Contact, Case or User IDs and those records are anonymized, but
> nothing below them is: pasting Case IDs leaves their EmailMessages untouched, because
> `Case_EmailMessage` reaches emails from the Account (`Parent.AccountId`), not from the Case.
> To start from Accounts' children, paste the Account IDs. See section 15.

The **before/after sample** works here too, on the resolved records. **No data is modified at
this step.**

### Step 4 — Review fields

Identical to section 9, filters included.

### Step 5 — Launch

**Launch Anonymization** is disabled until at least one valid record is resolved. The
confirmation modal shows the resolved scope. The audit log is written with
`TEKCO_RunMode__c = 'BY_ID'` and a brand filter label of `BY_ID (N record(s))`.

The sandbox guard, the concurrency refusal and the automation bypass all apply exactly as in
the By Criteria tab — it is the same launch path.

---

### SSN rules in the orgs

`SSN_UNIQUE` was shaped to pass every rule on `ACCCO_SocialSecurityNumber__pc` (Text 20) found in
AmerUAT, EmeaUAT, ApacUAT and FrUAT, so users can still save the patients after a run:

| Brand / country | Org | Rule | Requires |
|---|---|---|---|
| BR_VIT | all | Validation rule `CUSBR_NumericSocialSecNumber`, on every save | exactly 11 digits |
| BR_VIT | all | Validation rule `CUSBR_RequiredSocialSecNumber` | a value |
| Brazil | all | Trigger `BRA_SM_Account`, only when the SSN changes | CPF check digits |
| Brazil | AMER | Duplicate rule `TEKBR_AccountsWithIdenticalSocialSecurityNumber` (Block) | unique |
| AR_VIT | AMER | Duplicate rule `CUSCO_SSNARGDuplicateRule` (Block) | unique |
| NL_VIT | EMEA | Duplicate rule `CXNL_Duplicate_Patient_Rule` (Block), validation rule `PASNL_SocialSecurityNumberRequired` | unique, a value |
| Austria | all | Trigger `AUT_SM_Account`, only when the SSN changes | unique |
| France, except FR_VIT | FR | Validation rule `ACCDI_SSNMustIncludeOnlyDigits` | NIR structure; **inactive** |

Digits only and the original length meet the Brazilian rule; numbering per brand meets the
duplicate rules and the Austrian trigger. The CPF trigger is bypassed during a run and checks
nothing afterwards unless a user changes the SSN. If the French rule were activated, France
would need its own format.

The numbering lives in the `TEKCO_AnonymizationSequence__c` list custom setting, one row per
brand code (`(No brand)` for records without brand), created by the first run that meets the
brand. A preview shows the next numbers without taking them. Deleting a row restarts that
brand at 1, which can collide with values already given.

## 15. Known limitations

### No resume after a failure

The step plan lives only in the serialized batch state. If the job dies — storage limit, a
deployment mid-run, a platform incident — the remaining plan goes with it and the run must be
restarted from the beginning. Restarting is safe: every pattern is idempotent, and only records
that still differ are written.

### Failed records are not individually traceable past 200 errors

Counters stay exact. Identities do not, beyond the cap described in section 11.

### Coverage is whatever is configured

Nothing enumerates the PII the configuration does *not* cover. Task, Event and Chatter feeds,
for instance, are absent unless someone adds them. *Check Configuration* validates what is
configured; it cannot know what is missing.

### By ID follows one parent path per child object

Children are resolved from the parent each child rule names, and a child object keeps **one**
path: the first rule's parent and lookup. Today every child rule names `Account`, so By ID finds
children only from Account IDs, and the External ID mode offers only objects with a rule of their
own (no parent).

Starting from another object needs two changes: child rules naming that parent (EmailMessage via
`ParentId` from Case, for instance), and By ID following every parent path of a child object, not
the first one. Until then, a rule with a second parent on an already-configured child is ignored
in By ID, and nothing reports it.

### Emails: what the EmailMessage patterns leave behind

- **A deleted email's attachments stay.** `Case_EmailMessage` uses `EMAIL_MESSAGE_DELETE`, which
  deletes every email in scope, drafts included, in the field phase. Their ContentDocumentLinks go
  with them, but the files themselves stay in their owner's Files, with their content, linked to
  no record. The file phase runs later and no longer finds them.
- **With `EMAIL_MESSAGE_LOREM`, a draft keeps everything but the configured field.** Only that
  field is masked; `HtmlBody`, `Subject` and the addresses keep their values. A draft whose From
  address is no longer valid in the sandbox cannot be updated at all, which is why
  `Case_EmailMessage` now deletes them instead.

- **Emails with no Case are never touched.** `Case_EmailMessage` filters `ParentId != null`, and
  finds an email's brand through its Case. An email linked only to an Account (`RelatedToId`),
  like the Questionnaire Center reminders in AMER, stays in every run, By Criteria or By ID,
  unless its own Id is pasted in By ID.

These are accepted as they are for now.

#### Deleting every email, not only those of Cases (config only)

1. On `Case_EmailMessage`, empty `TEKCO_AdditionalFilter__c` (today `ParentId != null`).
2. **By Criteria**: tick EmailMessage and select **no brand**. Every email of the org is deleted,
   whatever it is linked to: Case, Account, ServiceAppointment, WorkOrder or nothing.
   - With brands selected, only the emails of those brands' Cases go, as today: the brand is read
     through the Case, and no config changes that. An email linked only to an Account has no brand
     for the tool.
   - `(No brand)` takes the emails with no Case, plus those whose Case has no brand, whatever the
     brand of the Account they are linked to.
3. **By ID**: pasting an email's own Id always works. To reach, from a pasted Account, the emails
   linked straight to it, set `TEKCO_ParentLookupFieldApiName__c` to `RelatedToId` (the parent
   stays `Account`). The emails of its Cases are then no longer found: By ID follows one route per
   object, and a second EmailMessage config with the other route is ignored.
4. Afterwards, set `ParentId != null` back, so a later run without brand does not delete every
   email again.

### Asset Files cannot be deleted

> `We can't delete this file because it's an asset file being referenced by one or more
> objects. To delete it, first remove all references to it.`

Salesforce enforces this at the platform level, regardless of permissions or the `allOrNothing`
DML setting. The file is counted as failed, the message goes to the audit log, and the rest of
the step continues. Either remove the asset references (Setup → CMS or Experience Cloud assets)
before re-running, or accept that those files stay.

### File deletion can be truncated by the DML ceiling

One parent can own hundreds of files, and a chunk can resolve more rows than the 10 000-row DML
limit allows. The delete service stops at the remaining budget and reports the shortfall rather
than failing. Re-launching processes what was left.

### Aborting a job by hand leaves the bypass raised until the next launch

`finish()` never runs, so the bypass is only restored when the next run is launched, from the
values recorded on the aborted run's audit log. Details and manual recovery in section 11.

### `ADDRESS_STREET_RANDOM` on a value with no number

A street value with no digit at all is left unchanged and recorded as a record with no
modification. Any other value has its first number replaced, whatever its size.

---

## 16. Where things live

| Concern | Class |
|---|---|
| By Criteria endpoints | `TEKCO_AnonymizationController` |
| By ID endpoints | `TEKCO_AnonymizationByIdController` |
| Turning a scope into a running chain | `TEKCO_AnonymizationLaunchService` |
| Everything the tool refuses, and the configuration check | `TEKCO_AnonymizationGuard` |
| Every Custom Metadata query | `TEKCO_AnonymizationConfigSelector` |
| What a run reads | `TEKCO_AnonymizationScopeQueryBuilder` |
| What runs next | `TEKCO_AnonymizationChainRunner` |
| Per-org resolution | `TEKCO_AnonymizationOrgConfigService` |
| Before/after sample | `TEKCO_AnonymizationPreviewService` |
| Scheduled entry point | `TEKCO_AnonymizationScheduler` |

Full architecture in [`SOLUTION_AND_ARCHITECTURE.md`](SOLUTION_AND_ARCHITECTURE.md).
