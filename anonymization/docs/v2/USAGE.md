# Anonymization - Usage

How to use the tool once it is deployed.

## 1. Checking the configuration

**Check Configuration** is the first button on the By Criteria tab. Click it after any change to
the Custom Metadata.

Each problem below is ignored at run time: the field keeps its personal data, the run still ends
in `Success`, and nothing tells you.

| Problem found | What happens if nobody checks |
|---|---|
| An object API name that does not exist in this org | Every rule on that object is skipped |
| A field API name that does not exist on its object | That rule is skipped |
| A pattern type with no active `TEKCO_AnonymizationPattern__mdt` record | The value is returned unchanged |
| A `TEKCO_AdditionalFilter__c` that does not parse | The run fails hours later instead of at launch |
| Two different filters on one object whose rules do different things | Every rule is applied to both filters' records (see [`CONFIGURATION.md`](CONFIGURATION.md), section 3.2) |

A clean configuration shows a green banner. Otherwise you get one warning per problem, with the
DeveloperName of the rule so you can find it in Setup.

**What it does not catch**: a filter that is valid but wrong, or a pattern that works but does
the wrong thing. Only the before/after sample shows those.

## 2. Choosing the scope (By Criteria)

### Brands

Limits the run to the records of the selected brands. Move brands from **Available** to
**Selected**, or click **Select All**. **No brand selected means every record is in scope.**

For each object, the tool uses the first of these that applies:

1. **The object has a brand field**: `TEKCO_Brand__c` in a standard org, or the lookup to the brand
   object (`TEKCO_BrandLookupFieldOnRecord__c`) in an org like Portugal. It filters on it.
2. **The object has the country field named in the org config** (`TEKCO_RecordCountryField__c`:
   `TEKCO_Country__c` in a standard org, `ALH_Country__c` in Portugal): it filters on the countries
   of the selected brands. The countries come from `TEKCO_CountryBrandSetting__mdt` in a standard
   org, or from the brand object's country field (`TEKCO_BrandCountryField__c`) in an org like
   Portugal. Preview Scope says so: "Filtered by country, not by brand: ...".
3. **The object is EmailMessage** and its Case has a brand field: it filters on the Case's brand.
4. **None of these**: no brand filter. The whole object is in scope, and Preview Scope says so:
   "Brand filter not applicable on: ...".

In Portugal, step 2 only concerns User (Account has the brand lookup, so step 1 applies). Both
Portugal brands have the country `PT`, so User is filtered the same way whatever the brand: the
users whose `ALH_Country__c` is `PT`.

**(No brand)**, first in the list, selects the records with an empty brand.

An object where none of the steps above applies is processed in full, whatever the selection.

### Objects

Only objects with at least one active rule are listed. **No object selected means every
configured object.** Changing the selection refreshes the Record Types list.

### Record Types

Shown only when the selected objects have rules for specific record types. Empty means every
record type.

## 3. Previewing

### 3.1 Scope preview: how many records

**Preview Scope** counts the records in scope for each object, with the brand and record type
filters applied, and loads the list of fields that will change.

Objects that only have files to delete show a dark badge. Their count is the number of **parent
records that have files**, not the number of files.

### 3.2 Before/after sample: what the values become

Pick an object in **Object to sample** and click **Show sample**.

The tool reads one record, applies the patterns in memory and shows a table with
`Record · Field · Pattern · Before · After`, one row per field that would change. **Nothing is
written.** It runs the same code as the batch (`applyPatternsTo()`), so what you see is what the
run will write.

This is the only way to catch a pattern that is configured and active but does the wrong thing.
It was added after a run ended in `Success` with the target e-mail addresses left as they were.
Look at the sample before every run on a configuration you have not used before.

## 4. Reviewing the fields

The **Fields to Anonymize** table lists every field that will change, grouped by object. Use
**Filter by field** and **Record Type** to shorten a long list.

| Column | Meaning |
|---|---|
| **Run** | Untick to leave the rule out of this run only. The rule itself is not changed. |
| **Rule** | Label of the configuration record. Two rules can share object, field and record type and still be different records. Check Configuration uses the same name. |
| **Field** | API name of the field. |
| **Pattern** | Algorithm applied. |
| **Record Type** | Record types the rule covers, for example `ACCCO_IndividualPerson, ACCCO_Patient`. Empty means every record type. |
| **Scope** | The rule's `TEKCO_AdditionalFilter__c`, if any. In By ID, it applies to the children found through a parent, not to the IDs you paste, so the By ID table has no Scope column. |
| **Del. History** | Ticked: the field's history is deleted after the run. Untick for this run only. |
| **Description** | Description from the pattern record. |

**Run: Select All / Deselect All** and **Del. History: Select All / Deselect All** work on the
whole list. **Del. History: Select All** only ticks fields whose rule has
`TEKCO_DeleteHistory__c = true`. It never turns history deletion on for other fields.

Unticking a rule excludes it by its DeveloperName, so two rules on the same field are excluded
separately. The **Scope** column tells them apart.

## 5. Launching

Click the red **Launch Anonymization**. A confirmation window lists the brands, objects, record
types, excluded fields and fields whose history is kept.

> **This cannot be undone.** The data is overwritten and the tool cannot restore it.

### One run at a time

A launch is refused while another run is in progress, with a message that names the run, who
started it and when:

> An anonymization run is already in progress (ANON-0000123, started by … on …). Two runs at once
> would leave the automation bypass in an inconsistent state. Wait for it to finish.

The reason is the bypass. A run saves the current bypass values as the "original" ones. If a
second run starts while the first is running, it saves `true` as the original and puts `true`
back at the end, which leaves automation off for that user. In the other order, the first run to
finish puts back `false` while the second is still writing, with every trigger and outbound sync
firing.

The check covers the whole org. It compares each `Running` audit log with the real
`AsyncApexJob` status, so a log left by a job that died does not block the tool. A log created
in the last **5 minutes** whose batch is not queued yet counts as running.

### Automation bypass

Just before the first batch, every checkbox of the bypass custom setting is set to `true` **for
the user who launches**. This turns off triggers, flows, validation rules and outbound sync for
the whole run. The original values are saved first and put back when the last step ends, with or
without errors.

The bypass is only raised once the tool knows there is something to do, so an empty scope never
touches it. If the audit log insert or the first batch fails (full storage, for example), the
bypass is put back before the error is shown.

If the org config leaves `TEKCO_BypassObjectApiName__c` empty (Portugal), the tool never touches
the bypass.

## 6. Monitoring

The run happens in the background. The page refreshes every 5 seconds while a run is in progress.

**Recent Runs** shows the last 20 runs of the current tab. The tabs are told apart by
`TEKCO_AnonymizationAuditLog__c.TEKCO_RunMode__c` (`BY_CRITERIA` or `BY_ID`). Older logs have
no value there and are sorted by their brand filter label instead.

| Column | Meaning |
|---|---|
| **Log #** | Audit log record name. |
| **Object(s)** | Objects processed. |
| **Brands** | Brand filter, or `BY_ID (N record(s))`. |
| **Status** | See below. |
| **Processed** | Records where at least one value changed. |
| **Failed** | Records in error. |
| **By** | User who launched the run. |
| **Started** | Start date and time. |

| Status | Meaning |
|---|---|
| `Running` | At least one step is still running. |
| `Success` | Everything processed, no errors. |
| `Partial` | Finished, but some records failed. The errors are on the audit log record (see below). |
| `Failed` | A run-level error stopped it, or its job failed or disappeared (set by Restore bypass or the next launch). |
| `Aborted` | Its job was aborted by hand. Set by Restore bypass or the next launch; until then the log says `Running`. |
| `Refused` | A scheduled launch was refused, for example because another run was in progress. |

**Processed** only counts records where a value actually changed. Records already anonymized, not
matching any rule, or with every target field empty are not counted. Deleted files and history
rows have their own counters.

**Where to read the errors.** Recent Runs does not show them, and the audit log object has no tab.
Read **Error Message** (`TEKCO_ErrorMessage__c`) on the audit log record, for example in Developer
Console > Query Editor:

```sql
SELECT Name, TEKCO_Status__c, TEKCO_ErrorMessage__c FROM TEKCO_AnonymizationAuditLog__c WHERE Name = 'ANON-0000123'
```

The record also opens at `/lightning/r/TEKCO_AnonymizationAuditLog__c/<Id>/view`; the Id is in the
toast shown at launch.

**Errors are capped.** Each message is cut to 200 characters, each step keeps 50 errors at most,
and a run keeps 200. The counters stay exact; the list of failed records does not.

### Aborting a run

**What happens.** When you click Launch, the tool switches on every bypass checkbox of **your
user** (triggers, flows, validation rules and outbound sync are off) and saves their previous
values on the audit log. The last batch of the run switches them back. If you abort a job in
**Setup > Apex Jobs**, that last step never runs:

- your bypass **stays on**: everything you do in the sandbox afterwards (edits, data loads, other
  tools) runs with automation off;
- the audit log **stays on `Running`**.

**How to restore it.** Use either:

- **Restore bypass**, in **Recent Runs** (both tabs). The button shows whenever a run of that tab
  is `Running`, so it is there right after an abort. It closes every `Running` run whose job has
  ended (as `Aborted`, or `Failed` if the job failed or no longer exists) and puts back the bypass
  values each one saved. A run that is really in progress is left alone. A message says how many
  runs were closed: if it says none, the run you see is still in progress.
- **Launching any new run**. It does the same thing before it starts, whoever launches it.

Errors the aborted run had already recorded stay on its audit log, after the closing message. In
AmerUAT, an abort on 03/12 left *AL Process Automation* with every flag on until this was done.

A run launched before `TEKCO_BypassSnapshot__c` existed saved nothing. Restore bypass closes it
and says the bypass state is unknown. Put the flags back by hand:

1. **Setup > Custom Settings > TEKCO Bypass Settings > Manage**.
2. Find the record of **your user**.
3. Untick the boxes to match what they were before the run, or **delete the user record** if you
   had none before. The org default then applies.
4. Edit a record that should fire a trigger and check that it does.

**Better: let the run finish.** Every pattern can run twice safely: a field is only written when
the new value differs from the current one. A run that ends with errors is fine, and launching
again only processes what is left. Abort only if you really have to, then launch again or clear
the flags straight away.

## 7. Scheduling a run

`TEKCO_AnonymizationScheduler` lets you run the tool after each refresh.

```apex
System.schedule('TEKCO Anonymization', '0 0 2 * * ?', new TEKCO_AnonymizationScheduler());
```

This covers **every configured object, every brand and every record type**, like the interface
with nothing selected. To test a schedule on a few records first, narrow it (record types,
objects, brands; `null` or empty means all):

```apex
System.schedule('TEKCO Anonymization test', '0 0 2 * * ?', new TEKCO_AnonymizationScheduler(
    new List<String>{ 'ACCCO_Patient' }, new List<String>{ 'Account' }, null));
```

A scheduled run goes through the same checks as any other: sandbox only, custom permission of the
user who scheduled it, one run at a time.

Nobody looks at the before/after sample before a scheduled run. Only schedule a configuration you
have already run from the interface, and check it again after any change to the rules or
patterns.

A refused launch (production org, missing permission, another run in progress) creates an audit
log with status **Refused** and the reason. It shows in Recent Runs.

**Schedule it once.** Two schedules firing at the same moment could both start before either one
writes its `Running` log. To prevent that, each scheduled run first locks the org-wide row of the
bypass setting named in the org config (`TEKCO_BypassSettings__c` in a TEKCO org). The second one
waits, then gets refused and logs a `Refused` run. Check **Setup > Scheduled Jobs** for duplicates
anyway. Launches from the interface do not take this lock.

## 8. Using the By ID (DataMig) tab

Use it to anonymize specific records with no brand filter. It is the recommended way after a data
migration.

### Step 1: Resolution mode

**Resolution mode** says what you paste:

- **ID**: Salesforce record IDs. You can mix object types.
- **External ID**: external identifier values. Pick the **Target object** and the **External ID
  field**. The fields offered come from the org's `TEKCO_ExternalIdFields__c` setting.

### Step 2: Paste the identifiers

One per line, separated by commas or semicolons, or mixed. The number of values found is shown
under the box. A run is limited to **50,000 records**.

### Step 3: Preview Scope

Finds every record in scope without starting anything:

1. Groups the values by object type.
2. Checks each type against the active rules.
3. Finds the children of each parent, through `TEKCO_ParentObjectApiName__c` and
   `TEKCO_ParentLookupFieldApiName__c`, with the child rules' `TEKCO_AdditionalFilter__c`, as By
   Criteria does. For example, the Contacts of person accounts are left out of the Contact rules
   because the Account rules already cover them.

| Section | Content |
|---|---|
| **Direct objects** | Objects whose IDs you pasted, with counts |
| **Resolved children** | Objects found through a parent, with counts and source (for example `via Account.AccountId`) |
| **Skipped IDs** | Values that could not be read, or whose object has no rule |

**Children are only found from Accounts.** Every child rule today has `Account` as its parent. If
you paste Contact, Case or User IDs, those records are anonymized but nothing below them is. For
example, pasting Case IDs leaves their emails as they are, because `Case_EmailMessage` reaches
emails through the Account (`Parent.AccountId`), not through the Case. Paste the Account IDs
instead. See section 9.

The before/after sample works here too. Nothing is written at this step.

### Step 4: Review the fields

Same as section 4.

### Step 5: Launch

**Launch Anonymization** stays disabled until at least one valid record is found. The confirmation
window shows the scope. The audit log gets `TEKCO_RunMode__c = 'BY_ID'` and the brand filter
label `BY_ID (N record(s))`.

The sandbox check, the one-run-at-a-time rule and the bypass work exactly as in By Criteria: both
tabs use the same launch code.

## 9. Known limitations

### No resume after a failure

The list of steps only exists inside the running batch. If the job dies (full storage, a
deployment during the run, a platform problem), the rest of the run is lost and you have to launch
again from the start. That is safe: every pattern can run twice, and only records that still
differ are written.

### Failed records are not all listed past 200 errors

The counters stay exact. The list of failed records stops at the limits given in section 6.

### Only what is configured is anonymized

Nothing lists the personal data the rules do not cover. Task, Event and Chatter, for example, are
not anonymized unless someone adds rules for them. Check Configuration checks the existing rules;
it cannot know what is missing.

### By ID follows one parent per child object

Each child object is reached through one parent only: the parent and lookup of its first rule.
Today every child rule uses `Account`, so By ID only finds children from Account IDs, and the
External ID mode only offers objects that have their own rules.

Starting from another object would need two changes: child rules that name that parent (for
example EmailMessage through `ParentId` from Case), and By ID following every parent of a child
object instead of the first one. Until then, a second parent on a child object is ignored in By
ID, and nothing tells you.

### Emails: what the EmailMessage patterns leave behind

- **Attachments of a deleted email stay.** `Case_EmailMessage` uses `EMAIL_MESSAGE_DELETE`, which
  deletes every email in scope, drafts included. Their file links go with them, but the files
  stay in their owner's Files, linked to nothing. The file step runs later and cannot find them.
- **With `EMAIL_MESSAGE_LOREM`, a draft keeps everything except the configured field.**
  `HtmlBody`, `Subject` and the addresses keep their values. A draft whose From address is no
  longer valid in the sandbox cannot be updated at all, which is why `Case_EmailMessage` deletes
  drafts instead.
- **Emails with no Case are never touched.** `Case_EmailMessage` filters on `ParentId != null`
  and gets the email's brand from its Case. An email linked only to an Account (`RelatedToId`),
  such as the Questionnaire Center reminders in AMER, is never processed, unless you paste its
  own ID in By ID.

These are accepted for now. To delete every email of the org, see
[`CONFIGURATION.md`](CONFIGURATION.md), section 7.

### Asset files cannot be deleted

```
We can't delete this file because it's an asset file being referenced by one or more objects. To
delete it, first remove all references to it.
```

Salesforce blocks this whatever the permissions. The file is counted as failed, the message goes
to the audit log, and the step carries on. Either remove the asset references (CMS or Experience
Cloud assets) and run again, or leave those files.

### File deletion can stop at the DML limit

One parent can have hundreds of files, and a chunk can reach more than the 10,000-row DML limit.
The tool stops at the limit and reports what was left instead of failing. Launch again to finish.

### `ADDRESS_STREET_RANDOM` on a street with no number

A street with no digit is left as it is and counted as not modified. Any other street has its
first number replaced.

## 10. Where things live

| What | Class |
|---|---|
| By Criteria endpoints | `TEKCO_AnonymizationController` |
| By ID endpoints | `TEKCO_AnonymizationByIdController` |
| By ID scope: IDs, external IDs, children | `TEKCO_AnonymizationByIdScopeService` |
| Starting a run | `TEKCO_AnonymizationLaunchService` |
| Every refusal, and Check Configuration | `TEKCO_AnonymizationGuard` |
| Ending a run, and closing aborted runs | `TEKCO_AnonymizationChainRunner` |
| Every Custom Metadata query | `TEKCO_AnonymizationConfigSelector` |
| What a run reads | `TEKCO_AnonymizationScopeQueryBuilder` |
| Per-org settings | `TEKCO_AnonymizationOrgConfigService` |
| Before/after sample | `TEKCO_AnonymizationPreviewService` |
| Scheduled runs | `TEKCO_AnonymizationScheduler` |
