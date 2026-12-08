# Data Anonymization: Configuration

What the tool anonymizes, and how, is set entirely in Custom Metadata
(**Setup > Custom Metadata Types**). **You can add or change a rule without deploying code.**

There are two types:

- `TEKCO_AnonymizationPattern__mdt`: **how** a value is transformed.
- `TEKCO_AnonymizationFieldConfig__mdt`: **which** field gets which pattern. One record per rule.

How to run the tool is in [`DEPLOYMENT_AND_USAGE.md`](DEPLOYMENT_AND_USAGE.md). Per-org settings
(`TEKCO_AnonymizationOrgConfig__mdt`) are in
[`DEPLOYMENT_NON_STANDARD_ORG.md`](DEPLOYMENT_NON_STANDARD_ORG.md).

## 1. After any change

1. Click **Check Configuration**. It finds rules that point to a missing object, field or pattern,
   and filters that do not parse.
2. Look at a **before/after sample** for the object you changed.

Together they stop a typo from turning into a run that reports `Success` with the field left as
it was.

## 2. Patterns: `TEKCO_AnonymizationPattern__mdt`

| DeveloperName | What it does |
|---|---|
| `NAME_FIRST_LETTER` | First letter, then the external ID, else the functional ID, else the Salesforce Id. `Jean Dupont` becomes `J0035g00000XyZAA`. |
| `NAME_FIRST_LETTER_SFID` | First letter + Salesforce Id, always. |
| `EMAIL_PLUS_EXTERNALID` | `base+externalId@domain`. |
| `EMAIL_PLUS_EXTERNALID_SUBDOMAIN` | Same, with the sandbox name added. |
| `EMAIL_PLUS_SFID` | `base+recordId@domain`. |
| `EMAIL_PLUS_SFID_SUBDOMAIN` | Same, with the sandbox name added. |
| `PHONE_MASK` | Keeps the first 4 characters and replaces the rest with zeros. |
| `SSN_SEQUENTIAL` | Digits of the same length as the original. Every record gets the same value, so a duplicate rule on the SSN blocks it. |
| `SSN_UNIQUE` | The next number of the record's brand, padded with zeros to the original length: an 11-character SSN becomes for example `00000001234`. Digits only, unique within a brand, new numbers on each run. See section 6. |
| `ADDRESS_STREET_RANDOM` | Replaces the first number with one from 1 to 999 based on the record Id: `12 rue de la Paix` becomes `347 rue de la Paix`. A record always gets the same number. |
| `LOREM_IPSUM` | Replaces the whole value with Lorem Ipsum. |
| `CLEAR` | Empties the field. |
| `ZERO_MASK` | Masking driven by a regex. |
| `EMAIL_MESSAGE_LOREM` | EmailMessage: a draft gets Lorem Ipsum in the configured field (`TextBody`); any other email is deleted. |
| `EMAIL_MESSAGE_DELETE` | EmailMessage: the email is deleted, draft or sent. `Case_EmailMessage` uses it, because a draft whose From address no longer matches a user or an org-wide address cannot be updated, and in a refreshed sandbox every user e-mail ends in `.invalid`. |
| `DELETE_CONTENT_DOCUMENT` | Deletes the record's files. Done in the file step; no field changes. |
| `KEEP` | Does nothing, on purpose. Needs no pattern record. |

Any other name uses the regex fields `TEKCO_RegexFind__c` and `TEKCO_RegexReplace__c`. That is how
`ZERO_MASK` works, and how you add a new transformation. **A name that is not in this list and has
no regex returns the value unchanged, and the run still says `Success`.** Check Configuration
reports it.

Deactivating a pattern record stops every rule that uses it.

### Pattern fields

| Field | Purpose |
|---|---|
| `TEKCO_Description__c` | Description shown in the interface. |
| `TEKCO_IsActive__c` | Must be ticked for the pattern to be used. |
| `TEKCO_BaseEmail__c` | Base address for `EMAIL_PLUS_*`, for example `sf_sap@airliquide.com.invalid`. |
| `TEKCO_ExternalIdField__c` | Field used as the external identifier. |
| `TEKCO_SsnLength__c` | `SSN_UNIQUE`: when set, every value takes this length instead of the original one. `SSN_SEQUENTIAL`: length used when the original is empty. |
| `TEKCO_RegexFind__c` | What to match. Empty means the whole value. |
| `TEKCO_RegexReplace__c` | Replacement. Supports `$1`, `$2`. |

### Keep `TEKCO_BaseEmail__c` filled

On every `EMAIL_PLUS_*` pattern. If it is empty, the pattern uses the record's current value as
the base: it adds to the value instead of replacing it, each run adds the ID again
(`base+ID+ID@…`), and the field ends up too long and the update fails. Check Configuration warns
about it.

### Every pattern can run twice

A second run computes the same values and writes nothing, so launching again after a failure is
safe. The one exception is `SSN_UNIQUE`, which gives new numbers on each run.

## 3. Field rules: `TEKCO_AnonymizationFieldConfig__mdt`

### 3.1 Fields

Required:

| Field | Purpose |
|---|---|
| `TEKCO_ObjectApiName__c` | Object. |
| `TEKCO_FieldApiName__c` | Field to anonymize. Leave empty for `DELETE_CONTENT_DOCUMENT`. |
| `TEKCO_PatternType__c` | DeveloperName of the pattern. |
| `TEKCO_IsActive__c` | Must be ticked. Untick it to switch a rule off without deleting it. |

Filtering:

| Field | Purpose |
|---|---|
| `TEKCO_RecordTypeDeveloperName__c` | Comma-separated list of the record types the rule covers, for example `ACCCO_IndividualPerson,ACCCO_Patient`. Empty means every record type. |
| `TEKCO_AdditionalFilter__c` | SOQL condition that limits the rule to part of the object. Shown in the **Scope** column. Written by an admin and used as written: it is checked at launch, not cleaned. |

Parent and child:

| Field | Purpose |
|---|---|
| `TEKCO_ParentObjectApiName__c` | Parent object. Filters the rule in By Criteria, and finds the children in By ID. |
| `TEKCO_ParentLookupFieldApiName__c` | Lookup field on the child that points to the parent: `AccountId`, not `Account`. |

History:

| Field | Purpose |
|---|---|
| `TEKCO_DeleteHistory__c` | Ticked: the field's history is deleted after the run. |

### 3.2 Record types and the additional filter

Both narrow a rule. They answer different questions, and you need both.

**The record type list says which population.** It is checked record by record during the run,
because each record carries its own `RecordTypeId`. So one rule can cover `Patient,Prescriber`
while another on the same object covers `Hospital`, and each applies to the right records.

**The additional filter says which part of the object**, when the record type is not enough. The
four `Contact_*` rules use `IsPersonAccount = false`: they cover every Contact except those of
person accounts, which the Account rules already handle. Without the filter, a patient's name,
e-mail and street would be processed twice. `Address` works the same way, split by parent
account.

**The catch**: a filter cannot be checked record by record, because it usually goes through a
relationship and the code only sees the record. If one object had two different filters on rules
that do different things, every rule would be applied to the records of both filters. Check
Configuration reports this. No org has that case today. `Address` is fine: both its filters lead
to the same field and the same pattern.

**Several rules on one object combine their filters with `OR`.** On `Address.Street`, one rule is
filtered to `ACCCO_IndividualPerson` and another to `ACCCO_Patient`, so the run reads both
populations. A ticked rule with no filter removes the limit for the whole object. Unticking a rule
removes its filter from the `OR`, which can only make the scope smaller.

## 4. Adding a rule

1. **Setup > Custom Metadata Types > TEKCO Anonymization Field Config > Manage Records > New**.
2. Label (for example `Patient PersonEmail`) and DeveloperName (`Patient_PersonEmail`).
3. Object, field, pattern, and tick `TEKCO_IsActive__c`.
4. If needed: record types, `TEKCO_DeleteHistory__c`, additional filter.
5. Save, click **Check Configuration**, then look at a **before/after sample** for that object.

Then add the record to `anonymization/manifest/package.xml` so the next
deployment carries it.

## 5. How a run is ordered

The launch builds a list of steps and runs them one after the other:

```
FIELD:Account   FIELD:Contact   CD:Case_ContentDocument   HISTORY:Account
```

Fields of every object first, then files, then history.

**This order matters.** Changing a tracked field creates a history row that holds the old value.
The history step runs last and builds its query at that point, so it catches those rows. Running
it earlier, or in parallel, would leave the old personal data in the history table.

Chunk sizes: **200** records for fields, **500** for files in By Criteria and **100** in By ID,
**2,000** for history rows.

## 6. SSN numbering

`SSN_UNIQUE` was designed to pass every rule on `ACCCO_SocialSecurityNumber__pc` (Text 20) found
in AmerUAT, EmeaUAT, ApacUAT and FrUAT, so users can still save patients after a run.

| Brand / country | Org | Rule | Needs |
|---|---|---|---|
| BR_VIT | all | Validation rule `CUSBR_NumericSocialSecNumber`, on every save | exactly 11 digits |
| BR_VIT | all | Validation rule `CUSBR_RequiredSocialSecNumber` | a value |
| Brazil | all | Trigger `BRA_SM_Account`, only when the SSN changes | CPF check digits |
| Brazil | AMER | Duplicate rule `TEKBR_AccountsWithIdenticalSocialSecurityNumber` (Block) | unique |
| AR_VIT | AMER | Duplicate rule `CUSCO_SSNARGDuplicateRule` (Block) | unique |
| NL_VIT | EMEA | Duplicate rule `CXNL_Duplicate_Patient_Rule` (Block), validation rule `PASNL_SocialSecurityNumberRequired` | unique, a value |
| Austria | all | Trigger `AUT_SM_Account`, only when the SSN changes | unique |
| France, except FR_VIT | FR | Validation rule `ACCDI_SSNMustIncludeOnlyDigits` | NIR structure; **inactive** |

Digits only, at the original length, pass the Brazilian rule. Numbering per brand passes the
duplicate rules and the Austrian trigger. The CPF trigger is bypassed during the run and only runs
again if a user changes the SSN. If the French rule were switched on, France would need its own
format.

The counters are in the `TEKCO_AnonymizationSequence__c` list custom setting: one row per brand
code (`(No brand)` for records without a brand), created by the first run that meets the brand.
A preview shows the next numbers without using them. Deleting a row restarts that brand at 1,
which can repeat numbers already given.

**Old SSNs in the `ANON` + Id format** (19 characters, from earlier runs): set
`TEKCO_SsnLength__c` to 11 on the `SSN_UNIQUE` pattern before the Brazil run, then empty it again
afterwards.

## 7. Deleting every email, not only those of Cases

By default, `Case_EmailMessage` only reaches emails linked to a Case (`ParentId != null`). To
delete every email of the org, change the configuration only:

1. On `Case_EmailMessage`, empty `TEKCO_AdditionalFilter__c`.
2. **By Criteria**: tick EmailMessage and select **no brand**. Every email is deleted, whatever it
   is linked to: Case, Account, ServiceAppointment, WorkOrder or nothing.
   - With brands selected, only the emails of those brands' Cases are deleted, as before. The
     brand comes from the Case, so an email linked only to an Account has no brand for the tool.
   - `(No brand)` takes the emails with no Case, plus those whose Case has no brand.
3. **By ID**: pasting an email's own ID always works. To reach the emails linked directly to a
   pasted Account, set `TEKCO_ParentLookupFieldApiName__c` to `RelatedToId` (the parent stays
   `Account`). The emails of its Cases are then no longer found, because By ID follows one route
   per object.
4. **Afterwards, put `ParentId != null` back**, or the next run with no brand deletes every email
   again.
