# Data Anonymization — Manual Test Plan

What to run by hand in a sandbox to validate the tool before trusting it with real data.
Written against what is actually implemented today; every expected result below comes from the
code, not from intent.

Companion to [`DEPLOYMENT.md`](DEPLOYMENT.md) and [`USAGE.md`](USAGE.md). Where a case fails, those guides
and [`DEPLOYMENT_NON_STANDARD_ORG.md`](DEPLOYMENT_NON_STANDARD_ORG.md) carry the remediation.

---

## Before you start

**This code has never been compiled against an org.** Everything was verified by static analysis.
Expect to fix a compile error or two on the first deployment — that is the single most valuable
thing you can do before testing anything else.

### What you need

| | |
|---|---|
| **Org** | A sandbox. Nothing can be launched in production; the guard blocks every entry point. |
| **User** | One holding **TEKCO Anonymization Admin**, and a second **without** it, for case 3. |
| **Data** | A handful of records per configured object, with the target fields populated — names, e-mails, phones, addresses. At least one record carrying a **file**, and at least one whose tracked field has **history rows**. |
| **Two browser tabs** | For the concurrency case. |
| **Setup access** | Custom Metadata Types, Custom Settings, Apex Jobs, Developer Console. |

### Take a snapshot first

Before any run, record the current values you are about to destroy — the anonymization is
irreversible and this tool restores nothing. Developer Console → Query Editor:

```sql
SELECT Id, FirstName, LastName, PersonEmail, Phone, PersonMailingStreet
FROM Account WHERE Id IN ('001...','001...')
```

Export the result. Several cases below compare against it.

### How to read a case

Each case states its **intent** (what would be broken if it failed), the **steps**, and the
**expected** result. Run them in order: the early ones set up the later ones.

---

# Group A — Deployment

## A1 — The deployment validates

**Intent**: nothing else is meaningful until the package compiles in this org.

**Steps**

Check first that no run is in flight — a chained run holds a serialized batch instance, and
redeploying the class it points at kills it mid-chain with the bypass left raised:

```sql
SELECT Id, Status, ApexClass.Name, CreatedDate FROM AsyncApexJob
WHERE Status IN ('Queued','Processing','Preparing','Holding') AND ApexClass.Name LIKE 'TEKCO_%'
```

Then, for a standard TEKCO org:

```bash
sf project deploy start --manifest anonymization/manifest/package-architecture-v2.xml \
    --dry-run --target-org <alias>
```

For Portugal, use `package-architecture-v2-Portugal.xml`.

**Expected**: the dry-run passes. Drop `--dry-run` and deploy.

## A2 — The five superseded classes are gone

**Intent**: the chain merge deleted five classes. Left behind, they still compile against code
that no longer exists and confuse anyone reading the org.

**Steps**: if this org carried the pre-merge version, deploy with the destructive companion:

```bash
sf project deploy start --manifest anonymization/manifest/package-architecture-v2.xml \
    --post-destructive-changes anonymization/manifest/destructiveChanges-architecture-v2.xml \
    --ignore-warnings --target-org <alias>
```

Then **Setup → Apex Classes**, search `TEKCO_`.

**Expected**: no `TEKCO_AnonymizationBatch`, `TEKCO_AnonymizationByIdBatch`,
`TEKCO_ContentDocumentByIdBatch`, `TEKCO_FieldHistoryByIdBatch`, `TEKCO_AnonymizationBatchUtils`.
Twenty-one production classes remain.

## A3 — The unit tests pass

```bash
sf apex run test --test-level RunLocalTests --result-format human --code-coverage --wait 20
```

**Expected**: the 17 anonymization test classes pass. On Portugal they are not deployed at all —
they are written against the TEKCO schema and would not compile there.

---

# Group B — Access

## B1 — The tab opens for an authorised user

**Steps**: open **TEKCO Data Anonymization** as a user holding the permission set.

**Expected**: two tabs, **By Criteria** and **By ID (DataMig)**. No red banner.

## B2 — It refuses an unauthorised user

**Intent**: every endpoint reads PII across arbitrary objects. The gate is checked server-side on
read-only endpoints too, not only on launch.

**Steps**: open the tab as the user **without** the permission set.

**Expected**: a red banner naming the **TEKCO Anonymize Data** custom permission. No brand list,
no object list, no data of any kind.

---

# Group C — Configuration check

*New in v2. This is the first button on the By Criteria tab, and the cheapest test in this plan.*

## C1 — A healthy configuration reports clean

**Steps**: click **Check Configuration**.

**Expected**: a green banner — *"Configuration checked: every object, field, pattern and filter
resolves."*

**If it is not green**, work through the findings before running anything else. Each one names a
config's DeveloperName and describes a field that would keep its PII on a run reporting `Success`.

## C2 — A non-existent object is reported

**Intent**: this is the failure the check exists for. Without it, a typo in an object name means
every config on that object is skipped at batch start, silently.

**Steps**: **Setup → Custom Metadata Types → TEKCO Anonymization Field Config → Manage Records**.
Pick an inactive config, or create one; set `TEKCO_ObjectApiName__c` to `No_Such_Object__c` and
`TEKCO_IsActive__c` to true. Save. Back in the tool, click **Check Configuration**.

**Expected**: a warning naming `No_Such_Object__c`, saying every config on it is silently skipped,
and naming the first one.

**Then undo it** — set `TEKCO_IsActive__c` back to false.

## C3 — A non-existent field is reported

**Steps**: same, but keep a real object and set `TEKCO_FieldApiName__c` to `No_Such_Field__c`.

**Expected**: a warning naming `<Object>.No_Such_Field__c` and the config that carries it. Undo.

## C4 — An unknown pattern type is reported

**Intent**: a pattern DeveloperName is a dispatch key, not a label. An unrecognised one falls
through to the regex default and, with no regex configured, returns the value **unchanged** on a
run that still reports `Success`.

**Steps**: set a config's `TEKCO_PatternType__c` to `NOT_A_PATTERN`. Check Configuration.

**Expected**: a warning naming the unknown type. Undo.

## C5 — A malformed additional filter is reported

**Intent**: `TEKCO_AdditionalFilter__c` is the one string that reaches dynamic SOQL without
validation. Malformed, it used to fail hours into a run.

**Steps**: set `TEKCO_AdditionalFilter__c` to `CreatedDate >>> TODAY` on the four `Contact_*`
configs, which share one filter (`IsPersonAccount = false`). Check Configuration.

**Expected**: **one** warning, naming the **configuration records** and not just the object —
*"the additional filter of Contact Email, Contact FirstName, Contact LastName (+1) is not a valid
condition on Contact…"*. The object alone would not say which of the four to open in Setup. Undo.

## C6 — `KEEP` is *not* reported

**Intent**: `KEEP` needs no pattern record — it is a deliberate no-op, skipped before the
transformation runs. Flagging it would cry wolf on the very first check.

**Steps**: with the standard TEKCO configuration in place (six Account configs use `KEEP`), click
**Check Configuration**.

**Expected**: nothing about `KEEP`. Same for `DELETE_CONTENT_DOCUMENT`, `EMAIL_MESSAGE_LOREM` and
`EMAIL_MESSAGE_DELETE`, each handled by its own phase.

---

# Group D — Scope and preview

## D1 — Preview counts are plausible

**Steps**: select one object, no brand, no record type. **Preview Scope**.

**Expected**: a count per object. Compare against the same filter in Query Editor:

```sql
SELECT COUNT() FROM Account WHERE ...
```

**Expected**: the two agree.

## D1b — The count now includes the additional filter

**Intent**: the scope count never applied `TEKCO_AdditionalFilter__c`. It announced more records
than the run would touch on every filtered object — `Contact`, `User`, `Address`,
`ALH_Address__c`. It now uses the same condition as the launch.

**Steps**: **Preview Scope** on `Contact`, then run the equivalent query by hand:

```sql
SELECT COUNT() FROM Contact WHERE Account.RecordType.DeveloperName = 'ACCCO_Patient'
```

**Expected**: the two agree, and the displayed count is **lower** than what the previous version
showed. It did not become wrong — it was wrong on the high side.

## D2 — The brand filter narrows the scope

**Steps**: preview with no brand, note the count. Select one brand, preview again.

**Expected**: the second count is lower, or equal if every record carries that brand. It must
never be **higher** — no brand selected means no brand restriction, which is the widest scope.

## D2b — Objects the brand filter cannot reach are named

**Intent**: `TEKCO_AnonymizationScopeQueryBuilder.brandCondition()` returns nothing for an object carrying no way to honour the
selection — no lookup to the brand object, no `TEKCO_Brand__c`, no `TEKCO_Country__c`. The run
then reads the **whole table**. The count said so; nothing said why. On a tool that destroys PII
irreversibly, an unfiltered scope has to be stated.

**Steps**: select one brand, plus at least one object with a brand field **and** one without
(on Portugal, `ALH_Prescription__c` or an object scoped only through its parent). **Preview
Scope**.

**Expected**: a warning line above the counts, naming exactly the objects with no brand field:

> Brand filter not applicable on: X, Y — these objects carry no brand field, so every record
> will be processed. The counts above already reflect that.

The named objects show their **full** total; the others are narrowed. Then change the brand
selection: the line **disappears** until the next preview — it must never describe a selection
the user has left. With no brand selected at all, no line appears: nothing was asked of it.

## D3 — The record type filter narrows the scope

**Steps**: same, with a record type.

**Expected**: strictly narrower or equal.

## D4 — A file-only object shows a parent count

**Steps**: preview an object whose only configured action is `DELETE_CONTENT_DOCUMENT`.

**Expected**: a dark badge on that line. The number is the count of **parent records that have
linked files**, not the number of files.

## D5 — Unticking a rule never widens the scope

**Intent**: the additional filter belongs to the rule, and an object's scope is the `OR` of the
filters of the rules still ticked. Removing a term from an `OR` can only narrow. The previous
shape kept one filter per object and had to read it *before* the exclusion check, or unticking
one field dropped the object's only filter and **widened** the run.

**Steps**: pick an object whose rules carry a `TEKCO_AdditionalFilter__c` — the **Scope** column
shows which. Preview scope, note the count. Untick one rule of that object. Preview again.

**Expected**: the count **falls, or stays equal**. Equal is normal when another ticked rule
carries the same filter, or when a ticked rule carries none. **It must never grow.**

---

## D6 — A brand with no country selects nothing

**Intent**: on an object that carries `TEKCO_Country__c` but no `TEKCO_Brand__c`, the brand is
mapped to countries. A brand with no country row must not drop the brand filter — it used to,
and the run then anonymized every country's records.

**Steps**: pick a brand that has no row in the brand-to-country mapping. Select it, with an object
keyed on `TEKCO_Country__c`. **Preview**.

**Expected**: 0 records for that object. Then pick a brand that has a mapping: the count is the
records of its countries only.

## D8 — `(No brand)` reaches the records with no brand

**Intent**: a run filtered by brands used to skip every record whose brand is empty.

**Steps**: select only `(No brand)` and `Account`. **Preview**. Compare with Query Editor:
`SELECT COUNT() FROM Account WHERE TEKCO_Brand__c = null`, restricted to the record types the
Account rules cover. Then add one brand and Preview again.

**Expected**: the first count matches the query. With the brand added, the count is the sum of
both.

## D7 — Preview counts follow the record-type selection

**Intent**: the counts used to ignore which rules the record-type selection keeps, while the run
drops them. An object whose rules all cover other record types was counted in full, and the run
then processed none of it.

**Steps**: select one record type, `ACCCO_Patient`, and an object whose rules all name other
record types. **Preview**.

**Expected**: 0 for that object. With an EmailMessage rule and a brand selected, the EmailMessage
count is the emails of that brand's Cases only.

---

# Group E — Before/after sample

*New in v2. It exists because a misconfigured pattern once produced a run reported `Success` with
the targeted e-mails left intact.*

## E1 — The sample shows real values

**Steps**: after a preview, pick an object in **Object to sample**, click **Show sample**.

**Expected**: a summary such as `1 record(s) sampled · 1 would change`, then a table of
`Record · Field · Pattern · Before · After` for **one** record, one row per field whose value
would change — a field the run would leave as it is (already anonymized, or empty) is not
listed. `Before` matches what Query Editor returns for that Id. Twenty is the server-side
ceiling, not the value used. The sample takes the first record in scope; sample a record that
still holds real values, or most rows will be missing.

## E2 — The sample writes nothing

**Intent**: this is the one claim that must not be taken on faith.

**Steps**: note `LastModifiedDate` for a sampled record before showing the sample:

```sql
SELECT Id, LastModifiedDate, PersonEmail FROM Account WHERE Id = '001...'
```

Show the sample. Re-run the query.

**Expected**: `LastModifiedDate` and the field values are **identical**. The sample performs no
DML at all.

## E3 — The sample matches what the run writes

**Intent**: the sample shares its transformation code with the batch. If the two ever diverge, the
sample stops being a safeguard.

**Steps**: sample an object and screenshot the `After` column. Launch a run over the same scope.
When it finishes, query the same records.

**Expected**: the stored values equal the `After` column, field for field, street numbers
included: `ADDRESS_STREET_RANDOM` derives the number from the record Id, so the sample and the run
compute the same one.

> The sample used to pick the **first** additional filter it found on the object while the run
> combined them all, so on `Address` it described a scope the run did not have. Both now call the
> same function. Sampling `Address` is the case that exercises it.

## E4 — Identifiers key on the right field

**Intent**: `EMAIL_PLUS_EXTERNALID` resolves its identifier through a four-step chain. Falling to
the last step silently substitutes the Salesforce Id.

**Steps**: sample an object carrying an `EMAIL_PLUS_EXTERNALID` config.

**Expected**: `After` reads `base+<externalId>@domain`, where `<externalId>` is the record's own
external identifier. **If it carries a Salesforce Id instead** (starts `001`, `003`, 15 or 18
characters), the chain fell through — on a non-standard org, check
`TEKCO_ExternalIdFields__c` on the org config record.

---

# Group F — Field selection

## F1 — An unticked field is not anonymized

**Intent**: exclusion travels as the configuration's `DeveloperName`, sent by the server and
echoed back unchanged, so an unticked rule is the rule the server skips.

**Steps**: untick exactly one field. Note its current value on a record in scope. Launch. When the
run finishes, query that record.

**Expected**: every other configured field changed; **the unticked one is untouched**.

## F2 — The same, on a field scoped to a record type

**Intent**: a record-type-scoped rule must be excludable on its own, without touching the other
rules on the same field.

**Steps**: repeat F1 with a config carrying `TEKCO_RecordTypeDeveloperName__c`, on a record of
that record type.

**Expected**: untouched.

## F3 — The field table filters work

**Steps**: use **Filter by field** with a partial API name, then **Record Type**.

**Expected**: the table narrows; the ticks you had set are preserved through filtering.

## F4 — Two rules on the same field are told apart, and ticked apart

**Intent**: `Address.Street` is carried by two configurations differing only by their additional
filter. They used to render as two identical rows sharing one exclusion key, so unticking either
unticked both, and no choice between them existed.

**Steps**: select `Address` and preview.

**Expected**: two rows for `Street`, distinguished by the **Rule** column (`IndividualP Address`
/ `Patient Address`) and by **Scope**, which shows each one's filter.

Untick `IndividualP Address`.

**Expected**: `Patient Address` **stays ticked**. Preview again — the count falls.

Re-tick it and untick `Patient Address` instead.

**Expected**: the mirror image. Each rule is independently selectable.

## F5 — A rule covering several record types

**Intent**: `TEKCO_RecordTypeDeveloperName__c` holds a **list**, and the TEKCO set is now merged:
the 26 `Account_*` rules each carry `ACCCO_IndividualPerson,ACCCO_Patient`. *(On the Portugal org
the configuration is not consolidated, so this case does not apply there.)*

**Steps**: select `Account` and preview.

**Expected**: **one** row for that field, its **Record Type** column showing both names. The
**Record Types** selector at the top of the page offers each name separately, and ticking either
one keeps the rule in the table.

Untick the rule.

**Expected**: it is excluded for **both** populations — it is one rule.

## F6 — The table survives a record-type selection

**Intent**: the Fields to Anonymize table filters client-side on the rule's record types. While
that filter compared the field as a single value, a merged rule reading
`ACCCO_IndividualPerson,ACCCO_Patient` matched no selected record type — **every Account rule
disappeared and the object looked unconfigured**.

**Steps**: select `Account`, preview, and confirm the table lists its rules. Now select
`ACCCO_Patient` in **Record Types**.

**Expected**: the table **still lists** the rules covering `ACCCO_Patient` — the 26 merged
`Account_*` rules and `Patient_MedicalRecordNumber`. Their **Record Type** column reads
`ACCCO_IndividualPerson, ACCCO_Patient` for the merged ones.

Select `ACCCO_IndividualPerson` instead.

**Expected**: the merged rules are still listed; `Patient_MedicalRecordNumber` is **gone** — it
covers Patients only.

Now use the table's own **Record Type** dropdown.

**Expected**: it offers `ACCCO_IndividualPerson` and `ACCCO_Patient` as **two separate options**,
not one combined `ACCCO_IndividualPerson,ACCCO_Patient` entry, and picking either keeps the
merged rules.

---

## F7 — Unticked rules survive a selection change

**Intent**: the field table is rebuilt when the objects or record types change. The unticked
rules used to be forgotten, so the run anonymized fields the user had excluded.

**Steps**: **Preview**, untick a rule and its **Del. History**. Change the record-type selection,
then change it back. **Preview** again. Then change the selection once more and press **Start**
without previewing.

**Expected**: after the second Preview, the rule is still unticked. In the confirmation dialog,
**Excluded Fields** and **History Disabled** name it.

---

# Group G — A By Criteria run, end to end

## G1 — The run completes

**Steps**: choose a small scope. **Launch Anonymization** → confirm.

**Expected**: the confirmation dialog summarizes brands, objects, record types, excluded fields
and history exclusions. After launch the Recent Runs table shows `Running`, refreshing every
5 seconds, then `Success`.

## G2 — The bypass is raised during, and restored after

**Intent**: the flags are scoped to your user, not to the batch. Left raised, every later action
you take in the sandbox runs with automation disabled and nothing warns you.

*Skip this case where `TEKCO_BypassObjectApiName__c` is blank — Portugal, for one. The tool never
touches the bypass there.*

**Steps**: **Setup → Custom Settings → TEKCO Bypass Settings → Manage**. Note the state of your
user's record, or its absence. Launch a run and re-open it **while it is running**. Re-open once
more after it completes.

**Expected**: during the run, every checkbox is ticked. Afterwards, exactly the state you noted
first — including the record being absent again if it was.

## G3 — The counters are right

**Steps**: read the Recent Runs row.

**Expected**: **Processed** counts source records where **at least one value actually changed**.
Records already anonymized, matching no rule, or with every target field blank are not counted.
File and history deletions have their own counters and are not folded into Processed.

## G4 — The run is idempotent

**Intent**: this is what makes re-launching after a failure safe.

**Steps**: launch the identical scope a second time.

**Expected**: `Success`, with **Processed** equal to the patients that have an SSN, and 0 for
every other object. A field is only written when the anonymized value differs from the current
one; every pattern computes the same value on a second run, `ADDRESS_STREET_RANDOM` included,
except `SSN_UNIQUE`, which gives each patient its brand's next number. Check that the SSNs keep
their length and that no two patients of a brand share one.

## G5 — The audit log is complete

**Steps**: open the audit log record.

**Expected**: `TEKCO_Status__c`, start and end time, the launching user, the job Id, the object
list, the brand filter, `TEKCO_RunMode__c = 'BY_CRITERIA'`, and the counters. Errors, if any, are
truncated at 200 characters, capped at 50 per step and 200 for the run — the counters stay exact
past those ceilings, the individual identities do not.

## G6 — The two tabs do not mix

**Steps**: look at Recent Runs in both tabs.

**Expected**: By Criteria runs only on the left, By ID runs only on the right. The discriminant is
`TEKCO_RunMode__c`; logs written before that field existed fall back to the old brand-filter test.

## G7 — Both Address populations are anonymized

**Intent**: the defect that motivated the change. Only one of the two `Address.Street` filters
was ever applied — whichever the platform returned first, with no `ORDER BY` deciding it — so one
population kept its street numbers, silently, on a run reporting `Success`.

**Steps**: before the run, note the street of one address whose parent Account is an
`ACCCO_IndividualPerson` **and** one whose parent is an `ACCCO_Patient`:

```sql
SELECT Id, Street, ACCCO_RelatedAccount__r.RecordType.DeveloperName FROM Address
WHERE ACCCO_RelatedAccount__r.RecordType.DeveloperName IN ('ACCCO_IndividualPerson','ACCCO_Patient')
```

Run with both `Address` rules ticked. Re-query.

**Expected**: **both** street numbers have changed. If one is untouched, the `OR` did not reach
it — compare the two rows' **Scope** values against the record's parent record type.

> `ADDRESS_STREET_RANDOM` replaces the number with one from 1 to 999 derived from the record Id.
> A street that already holds that number stays as it is, so compare against the number before the
> run.

## G8 — Coverage is respected per population

**Intent**: a rule covering only part of an object's populations must not reach the others. On
TEKCO, `Patient_MedicalRecordNumber` is the case — it covers `ACCCO_Patient` only, while the 26
merged `Account_*` rules cover both populations. On Portugal, 11 rules are in that case.

**Steps**: run over `Account`. Then query an `ACCCO_IndividualPerson` record.

**Expected**: its `HealthCloudGA__MedicalRecordNumber__c` is **untouched**, while its name, e-mail
and phone did change.

Same check the other way round on a record of a population a given rule does **not** cover.

**Expected**: the field that rule drives is **untouched** on that record, while the fields driven
by rules covering it did change.

## G9 — A record-type selection actually narrows the run

**Intent**: the selection must limit what is **written**, not just what the preview shows. A rule
covering `ACCCO_IndividualPerson,ACCCO_Patient` used to survive a selection of `ACCCO_Patient`
alone and then reach both populations, while the count and the sample showed only Patients. The
run reported `Success`, and the extra records were already overwritten.

**Steps**: note a field value on one `ACCCO_IndividualPerson` account and one `ACCCO_Patient`
account:

```sql
SELECT Id, FirstName, PersonEmail, RecordType.DeveloperName FROM Account
WHERE RecordType.DeveloperName IN ('ACCCO_IndividualPerson','ACCCO_Patient') LIMIT 10
```

Select `Account`, select **`ACCCO_Patient` only** in **Record Types**, and run.

**Expected**: the `ACCCO_Patient` account is transformed. **The `ACCCO_IndividualPerson` account
is untouched** — same values, and its `LastModifiedDate` unchanged.

**Then check the two agree**: the count shown by *Preview Scope* for that selection should match
the **Processed** column of the audit log, give or take records that were already anonymized.

## G10 — The audit log refreshes on its own

**Intent**: the log list polls while a run is `Running`. It used to stop on the first tick, so
the badge stayed on `Running` until the page was refreshed.

**Steps**: launch a run that lasts a few minutes, from each tab in turn. Do not refresh the page.

**Expected**: the badge moves from `Running` to `Success` (or `Partial`) on its own, within about
one poll interval of the run ending.

## G11 — Draft and sent emails on a Case

**Intent**: `Case_EmailMessage` uses `EMAIL_MESSAGE_DELETE`: it deletes drafts and sent emails
alike, so a draft whose From address is no longer valid in the sandbox cannot fail the update.

**Steps**: on a Case inside the run's scope, create two EmailMessages — one with Status `Draft`,
one sent. Note their Ids. Run the `Case_EmailMessage` config.

**Expected**: both emails are deleted, and the run reports no *"invalid From email address"*
error. The counters include both.

---

# Group H — History and files

## H1 — Field history is deleted where configured

**Intent**: this validates the phase ordering. Anonymizing a tracked field *creates* the history
row holding the old value; the history step runs afterwards precisely to catch it. If the order
ever changed, the replaced PII would sit in the history table.

**Prerequisite**: **Delete Field History** enabled at org level *and* on the permission set.
Without it, history is silently left in place.

**Steps**: pick a record whose tracked, history-enabled field has rows:

```sql
SELECT Id, Field, OldValue, NewValue, CreatedDate FROM AccountHistory
WHERE AccountId = '001...' ORDER BY CreatedDate DESC
```

Run over it, then re-query.

**Expected**: no history rows for the anonymized fields — **including the row the run itself just
created**. That last point is the whole test.

## H2 — Unticking Del. History keeps the history

**Steps**: untick **Del. History** for one field, run, re-query.

**Expected**: history rows for that field survive; the others are gone.

## H3 — Del. History: Select All does not over-reach

**Steps**: click **Del. History: Deselect All**, then **Select All**.

**Expected**: only fields originally configured with `TEKCO_DeleteHistory__c = true` come back
ticked. It never enables history deletion for a field that was not configured for it.

## H4 — Files are deleted

**Steps**: note the files on a record configured with `DELETE_CONTENT_DOCUMENT`:

```sql
SELECT ContentDocumentId, ContentDocument.Title FROM ContentDocumentLink
WHERE LinkedEntityId = '001...'
```

Run, re-query.

**Expected**: gone. The audit log's documents-deleted counter matches.

## H5 — An asset file fails without stopping the run

**Steps**: if the org has one, include a record whose file is an asset file.

**Expected**: the run finishes `Partial`. The **Error Message** field of the audit log record carries *"We can't delete
this file because it's an asset file…"*. Every other file was still deleted. This is a platform
restriction, not a permissions problem.

## H6 — History is deleted only where the field is anonymized

**Intent**: history deletion used to cover every configured field on the object, for the
record types of all its rules together. A field anonymized only on Hospital accounts lost its
history on Patient accounts too.

**Steps**: pick a field with history tracking whose rule names one record type. Edit that field
on one record of the rule's record type and on one record of another record type. Run.

**Expected**: the history row is deleted on the first record and **kept** on the second.

---

# Group I — By ID

## I1 — Pasting IDs, every accepted format

**Steps**: in **Resolution mode = ID**, paste in turn: one Id per line; comma-separated;
semicolon-separated; a mix of the three with stray spaces; 15-character and 18-character forms;
Ids of two different object types together.

**Expected**: the counter under the box (`N ID(s) detected`, updated when the box loses focus)
matches what you pasted, in every format.

## I2 — Unusable values are reported, not swallowed

**Steps**: add a line of nonsense, and an Id of an object with no configuration.

**Expected**: **Preview Scope** lists them under **Skipped IDs**. The valid ones still resolve.

## I3 — Children are resolved

**Steps**: paste parent Ids only — Accounts, say — where a child object is configured with
`TEKCO_ParentObjectApiName__c` and `TEKCO_ParentLookupFieldApiName__c`.

**Expected**: **Resolved children** lists the child object with a count and its source, e.g.
`via Account.AccountId`.

**If children do not appear**: `TEKCO_ParentLookupFieldApiName__c` must be the lookup field's API
name — `AccountId`, not `Account`. This is the most common configuration error on this path.

## I4 — Resolution by external ID

**Steps**: switch **Resolution mode** to `EXTERNAL_ID`. Pick a **Target object** and an
**External ID field**, paste external identifier values.

**Expected**: the field list offers only that org's configured external ID fields. Preview
resolves the matching records; values matching nothing land in Skipped.

## I5 — The run is scoped to exactly those records

**Intent**: a By ID run must never widen to the whole object.

**Steps**: launch on three records. Query a fourth, in the same object and record type, that you
did **not** list.

**Expected**: the fourth is untouched.

## I6 — The audit log identifies the mode

**Expected**: `TEKCO_RunMode__c = 'BY_ID'`, brand filter reading `BY_ID (N record(s))`, and the
row appears only in the By ID tab.

## I7 — The cap holds

*Optional, only if you can produce the volume.* Paste enough Ids that parents **and their
resolved children together** exceed 50 000, then launch.

**Expected**: the launch is refused with the resolved count and the ceiling — *"… records
resolved (parents and children), maximum 50000. Narrow the ID list, or use the By Criteria tab
for a scope of this size."* The check happens at launch, not at preview, and counts children:
a few thousand parents with a fan-out can trip it.

---

# Group J — One run at a time

*New in v2, and the case most worth running: two concurrent runs corrupt the automation bypass in
a way nothing reports.*

## J1 — A second launch is refused while the first runs

**Steps**: launch a run large enough to last a minute. In a **second browser tab**, open the tool
and try to launch anything.

**Expected**: a refusal naming the run, who started it and when — *"An anonymization run is
already in progress (…, started by … on …). Two runs at once would leave the automation bypass in
an inconsistent state. Wait for it to finish."*

## J2 — Across users, not just across tabs

**Steps**: repeat with a second authorised user while the first user's run is in flight.

**Expected**: same refusal. The check is org-wide.

## J3 — Both tabs are covered

**Steps**: with a By Criteria run in flight, try to launch from the **By ID** tab, and the
converse.

**Expected**: refused both ways. There is one launch path; both tabs go through it.

## J4 — A finished run stops blocking

**Steps**: wait for the run to reach `Success`. Launch again.

**Expected**: it starts normally.

## J5 — A stale log does not lock the tool out for ever

**Intent**: a log left on `Running` by a job that died without reaching `finish()` must not
condemn the tool. The guard corroborates each log against the real `AsyncApexJob` status.

**Steps**: Developer Console → Execute Anonymous, forge a stale log:

```apex
insert new TEKCO_AnonymizationAuditLog__c(
    TEKCO_Status__c    = 'Running',
    TEKCO_StartTime__c = Datetime.now().addHours(-2),
    TEKCO_JobId__c     = '707000000000000AAA'   // a job that does not exist
);
```

Try to launch.

**Expected**: the launch **is allowed** — the job is unknown, so the log is stale.

Now the other half: insert a log with `TEKCO_StartTime__c = Datetime.now()` and **no**
`TEKCO_JobId__c`. Try to launch.

**Expected**: refused — a launch under five minutes old with no job yet is treated as live. Wait
past five minutes, try again: allowed.

**Clean up both forged logs afterwards.**

## J6 — A later step still blocks

**Intent**: each step of the chain records its own job on the audit log. The guard used to see
only the first batch's job, so once that batch finished, a second run could start while later
steps were still running, and leave the bypass raised for good.

**Steps**: launch a run over several objects, with history or files, so it has several steps.
In Setup → Apex Jobs, wait until the **first** batch is `Completed` while a later one is still
`Processing`. Try to launch from a second tab.

**Expected**: refused, as in J1. On the audit log, `TEKCO_JobId__c` holds the job that is
running now, not the first one.

---

# Group K — Failure paths

## K1 — Production is refused

**Steps**: if you have a way to reach a production org with the package deployed, open the tab and
try to launch.

**Expected**: refused. Deploying to production is harmless; nothing can be run there.

## K2 — An abort is repaired by the next launch

**Intent**: an aborted run skips `finish()` and leaves the bypass raised. The next launch must
put it back from the values the run recorded, or every later run would capture the raised state
and restore it.

*Skip where `TEKCO_BypassObjectApiName__c` is blank.*

**Steps**: launch a run, then **Setup → Apex Jobs → Abort**. Open
**Setup → Custom Settings → TEKCO Bypass Settings → Manage**.

**Expected**: every checkbox on your user's record is **still ticked**, and the audit log stays
on `Running`. Its `TEKCO_BypassSnapshot__c` holds the values from before the run.

**Then press Restore bypass** in Recent Runs, or launch again with any small scope. Open the
custom setting again.

**Expected**: the aborted log is `Aborted`, its error message says the bypass was restored, and
your record shows the values from before the first run until the new run raises them again. When
the new run ends, they are the same values.

## K3 — A run with errors still restores the bypass

**Steps**: engineer a failure — a validation rule the bypass does not cover, or a required field
emptied by a `CLEAR` config. Launch.

**Expected**: the run ends `Partial` or `Failed`, the errors are in the audit log, and the bypass
is restored. Handled failures still reach `finish()`.

## K4 — A launch that fails before starting restores the bypass

**Intent**: the bypass is raised just before the first batch. If the audit log insert fails —
storage limit — it must be put back before the error surfaces.

**Steps**: reproducible only in an org at 100% data storage. If you have hit
`STORAGE_LIMIT_EXCEEDED` before, check the bypass state afterwards.

**Expected**: the error is shown, no run starts, no audit log is created, and the bypass flags are
**not** left raised.

## K5 — An empty scope changes nothing

**Steps**: build a filter combination that matches no record — a brand with no data, say — and
launch.

**Expected**: a "nothing to do" message. **No audit log is created, and the bypass is never
raised** — it is only raised after that check passes.

## K6 — A chunk that throws is reported

**Intent**: a chunk that throws an uncaught exception (a CPU or other limit) is rolled back, so
its records keep their values. The run used to say `Success`. Each batch now reads the job's
`NumberOfErrors` and reports it.

**Steps**: create a temporary trigger that exceeds the CPU limit for one record, for example on
Contact:

```apex
trigger TEKCO_TempChunkFail on Contact (before update) {
    for (Contact c : Trigger.new) {
        if (c.LastName == 'CHUNKFAIL') { while (true) {} }
    }
}
```

Set one in-scope Contact's last name to `CHUNKFAIL`. Run a By Criteria run on Contact.

**Expected**: the run ends `Partial`. The audit log names Contact and says how many chunks were
rolled back. The other chunks are anonymized; the bypass is restored.

**Delete the trigger afterwards.**

---

# Group L — Scheduling

*New in v2.*

## L1 — A scheduled run starts

**Steps**: Developer Console → Execute Anonymous, a few minutes out:

```apex
System.schedule('TEKCO Anonymization Test', '0 35 14 * * ?', new TEKCO_AnonymizationScheduler());
```

Watch **Setup → Scheduled Jobs**, then **Apex Jobs**.

**Expected**: at the appointed minute a run starts over **every configured object and every
brand** — a scheduled run narrows nothing. An audit log appears with
`TEKCO_RunMode__c = 'BY_CRITERIA'`.

## L2 — The guards still apply to it

**Steps**: schedule one for a minute when a manual run is deliberately in flight.

**Expected**: no second run starts. The refusal is written to the debug log, not to the audit log —
the audit log only exists once a run actually starts. A `Schedulable` that swallows its exception
leaves nothing else to read.

**Then unschedule the test job.**

---

# Sign-off

| Group | Cases | Result | Notes |
|---|---|---|---|
| A — Deployment | A1–A3 | | |
| B — Access | B1–B2 | | |
| C — Configuration check | C1–C6 | | |
| D — Scope and preview | D1, D1b, D2, D2b, D3–D8 | | |
| E — Before/after sample | E1–E4 | | |
| F — Field selection | F1–F7 | | |
| G — By Criteria run | G1–G11 | | |
| H — History and files | H1–H6 | | |
| I — By ID | I1–I7 | | |
| J — One run at a time | J1–J6 | | |
| K — Failure paths | K1–K6 | | |
| L — Scheduling | L1–L2 | | |

## If you can only run six

**C1** the configuration is clean · **E2** the sample writes nothing · **E3** the sample matches
the run · **D5** unticking a rule never widens the scope · **G7** both Address populations are
reached · **G2** the bypass comes back down · **G9** a record-type selection narrows the run · **J1** a second launch is refused.

Those six cover the failures that are both plausible and silent. Everything else announces itself.
