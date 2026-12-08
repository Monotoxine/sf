# Deploying to a Non-Standard Org

## When to use this document

[`DEPLOYMENT.md`](DEPLOYMENT.md) covers a **standard org** — one following
the TEKCO schema conventions: brands as a picklist on `Account`, `TEKCO_FunctionalId__c` as the
functional identifier, `TEKCO_BypassSettings__c` driving the automation bypass.

Use **this** document when the target org departs from any of those. It replaces sections 1 to 5
of the standard guide. Everything after that — checking the configuration, previewing, launching,
monitoring, configuring rules — applies unchanged.

The Portugal (ALH) org is the worked example throughout, but nothing here is Portugal-specific.

---

## At a glance

| # | Step | Frequency |
|---|---|---|
| **1** | [Prerequisites](#1-prerequisites) — permissions, storage, an org config record | Once, then re-checked after each refresh |
| **2** | [Deploy the package](#2-deploying-the-package) — the org's own manifest, never `package.xml` | Each deployment |
| **3** | [Post-deployment steps](#3-post-deployment-steps) — permission set, tab, field history | Each deployment |
| **4** | [Sandbox refresh checklist](#4-sandbox-refresh-checklist) | After every refresh |
| **5** | [Access the interface and verify](#5-accessing-the-interface-and-verifying) | Each deployment |

Section 6 onwards is reference: how the configuration works, what each field drives, the
Portugal example, and troubleshooting.

---

# Part 1 — Deployment

## 1. Prerequisites

Everything in [§1 of the standard guide](DEPLOYMENT.md#1-prerequisites) still applies —
in particular enabling **Delete Field History**, without which history records are silently left
in place. The following are additional.

### The org must be a sandbox

`TEKCO_AnonymizationGuard.assertIsSandbox()` blocks every entry point, and every batch
re-checks it at `start()`. Deploying to production is harmless; nothing can be launched there.

### An org config record must exist and match this org's domain

A `TEKCO_AnonymizationOrgConfig__mdt` record must carry this org's domain prefix in
`TEKCO_OrgDomain__c`. Read the value from **Developer Console → Execute Anonymous**:

```apex
System.debug(URL.getOrgDomainUrl().getHost().substringBefore('.'));
```

> **If no record matches, nothing fails.** The service silently falls back to the standard TEKCO
> defaults, and the org behaves as if it were a standard one — empty brand list, wrong functional
> ID field. See [section 6](#6-what-makes-an-org-non-standard-and-how-it-is-resolved).

If this org has no config record yet, do [section 11](#11-onboarding-an-org-that-has-no-config-yet)
first.

### Every custom permission the permission set grants must exist in the org

`TEKCO_AnonymizationAdmin` grants custom permissions that may belong to other applications
(`CXFCO_BypassCustomValidations`, `CXFCO_BypassOutboundSynchronization`). Portugal uses its own
`TEKCO_AnonymizationAdmin_PT`, the same access without those two, which no rule reads there. For
another org that does not own them, deployment fails with:

```
In field: customPermission - no CustomPermission named ... found
```

Ship the missing definitions in this org's manifest — see
[section 11, step 4](#step-4--supply-any-missing-custom-permissions).

### The org must have free data storage

A run begins by inserting an audit log record. At 100% data storage that insert fails with
`STORAGE_LIMIT_EXCEEDED`; the launch service restores the bypass and rethrows, so the run never
starts. See [section 13](#13-troubleshooting).

### No run may be in flight during a deployment

A chained run holds a serialized `Database.Stateful` instance. Deploying over the class it points
at kills the run mid-chain, leaving the bypass raised and the audit log stuck on `Running`:

```apex
SELECT Id, Status, ApexClass.Name, CreatedDate FROM AsyncApexJob
WHERE Status IN ('Queued','Processing','Preparing','Holding') AND ApexClass.Name LIKE 'TEKCO_%'
```

---

## 2. Deploying the package

A non-standard org is deployed from **its own standalone manifest**, in a single command:

```bash
sf project deploy start --manifest anonymization/manifest/package-<Org>.xml --target-org <alias>
```

For Portugal:

```bash
sf project deploy start --manifest anonymization/manifest/package-architecture-v2-Portugal.xml --target-org <portugal-alias>
```

> **Do not deploy `package.xml` to a non-standard org.** It carries the standard TEKCO field
> configs, which name objects and fields that do not exist there, plus the standard org config
> records. The org-specific manifest is self-contained: Apex, LWC, objects and layouts, the tab and
> application, the permission set, the custom permissions, the shared patterns, and this org's own
> field configs and org config record.

Because manifest-driven deploys only take the members they list, the separation works both ways:
org-specific records never leak into a standard org, and standard field configs never reach this
one.

### Upgrading an org that carries the pre-merge version

The architectural work merged the By Criteria and By ID batch chains, **deleting five classes**.
They must disappear in the same deployment that installs their replacements. Portugal has its own
destructive manifest, which also removes the three v1 fields, the `TEKCO_AnonymizationAdmin`
permission set and the two CXFCO custom permissions:

1. Remove every assignment of `TEKCO_AnonymizationAdmin` (Setup → Permission Sets →
   TEKCO Anonymization Admin → Manage Assignments). A permission set still assigned cannot be
   deleted, and the whole deployment is rolled back.
2. Deploy (add `--dry-run` first to validate):

```bash
sf project deploy start \
    --manifest anonymization/manifest/package-architecture-v2-Portugal.xml \
    --post-destructive-changes anonymization/manifest/destructiveChanges-architecture-v2-Portugal.xml \
    --ignore-warnings --test-level NoTestRun --target-org <alias>
```

3. Assign `TEKCO_AnonymizationAdmin_PT` (Step 1 below).

| Deleted | Replaced by |
|---|---|
| `TEKCO_AnonymizationBatch`, `TEKCO_AnonymizationByIdBatch` | `TEKCO_AnonymizationFieldBatch` |
| `TEKCO_ContentDocumentByIdBatch` | `TEKCO_ContentDocumentBatch` |
| `TEKCO_FieldHistoryByIdBatch` | `TEKCO_FieldHistoryBatch` |
| `TEKCO_AnonymizationBatchUtils` | `TEKCO_AnonymizationGuard` + `TEKCO_AnonymizationConfigSelector` |

`package-architecture-v2-Portugal.xml` is the current Portugal package: the 21 production classes,
the LWC, the five objects with their fields, the app, the `TEKCO_AnonymizationAdmin_PT` permission
set, the `TEKCO_AnonymizeData` custom permission,
the 16 shared patterns, the `ALH_Portugal` org config and the 21 `ALH_*` field configs. It
overwrites the org's `ALH_*` records of the same name: retrieve them first if they were edited in
Setup. The older `package-architecture-Portugal.xml` deploys no CustomMetadata records at all.

---

## 3. Post-deployment steps

### Step 1 — Assign the permission set

Grant **TEKCO Anonymization Admin** to every user who needs the tool
(**Setup → Users → Permission Set Assignments**). In Portugal it is **TEKCO Anonymization Admin PT**
(`TEKCO_AnonymizationAdmin_PT`).

### Step 2 — Make the tab reachable

If the manifest ships a dedicated Lightning application — Portugal ships `Data_Anonymization` —
the **TEKCO Data Anonymization** tab is already in it and there is nothing to do. Otherwise add
the tab via **Setup → App Manager → Navigation Items**.

### Step 3 — Enable Delete Field History

Org level (**Setup → User Interface**) *and* on the permission set (**System Permissions →
Delete Field History**). Both are required.

### Step 4 — Confirm the org config matched

Open the tool and check that the **Brands** list is populated. This is the fastest proof that
`TEKCO_OrgDomain__c` matched: an empty list almost always means it did not.

---

## 4. Sandbox refresh checklist

After each refresh the org reverts to production state. Repeat:

- [ ] **Re-read the org domain prefix** — it changes with the sandbox name:
      `System.debug(URL.getOrgDomainUrl().getHost().substringBefore('.'));`
- [ ] **Update `TEKCO_OrgDomain__c`** in the org config record if the value changed, and commit it.
- [ ] Redeploy: `sf project deploy start --manifest anonymization/manifest/package-<Org>.xml --target-org <alias>`
- [ ] Reassign the **TEKCO Anonymization Admin** permission set.
- [ ] Re-enable **Delete Field History**, org level and permission set.
- [ ] Verify the tab appears in the navigation app.
- [ ] Confirm the **Brands** list is populated — proves the domain still matches.
- [ ] Click **Check Configuration** — it must come back clean.
- [ ] Run **Preview Scope** and look at a **before/after sample** for at least one object before
      launching anything.

> The first two items are the ones that do not exist in the standard guide, and the ones most
> often missed. A refreshed sandbox with a stale domain value looks fully deployed and behaves
> like a standard org.

---

## 5. Accessing the interface and verifying

The tool lives on the **TEKCO Data Anonymization** tab.

> **Prerequisite:** the **TEKCO Anonymize Data** custom permission, granted by the
> **TEKCO Anonymization Admin** permission set. The LWC reads it directly
> (`@salesforce/customPermission/TEKCO_AnonymizeData`), so without it the interface does not
> render.

Two tabs, as in a standard org:

- **By Criteria** — anonymization by brand, object and record type
- **By ID (DataMig)** — targeted anonymization from an explicit list of record IDs or external IDs

Verify in this order, stopping at the first failure:

1. **The tab opens** → the custom permission is granted.
2. **Check Configuration comes back clean** → every configured object and field exists in this
   org, every pattern resolves, every additional filter parses. This is the single most valuable
   check on a non-standard org, because the characteristic failure here is a field config naming
   an object or a field that exists in the TEKCO schema and not in this one. Without the check,
   each such config is silently skipped at run time and the field keeps its PII while the run
   reports `Success`.
3. **The Brands list is populated** → the domain matched and brand resolution works.
4. **Preview Scope returns plausible counts** → scope building and brand traversal work.
5. **A before/after sample shows the expected values** → the patterns are keying on this org's
   identifiers, not degrading to the Salesforce Id. This is what confirms
   `TEKCO_ExternalIdFields__c` took effect; see [section 8](#8-what-the-configuration-drives-at-runtime).
6. **A run on a handful of records produces the expected values** → see
   [section 12](#12-worked-example--portugal-alh).

---

# Part 2 — Reference

## 6. What makes an org non-standard, and how it is resolved

The package absorbs three kinds of divergence through configuration alone. No code fork is
needed, and none should ever be created.

| Axis | Standard org | Non-standard example (Portugal) |
|---|---|---|
| **Brand** | `TEKCO_Brand__c` picklist on `Account` | records of a lookup object, `ALH_Brand__c` |
| **Identifiers** | `TEKCO_FunctionalId__c`, `TEKCO_ExternalId__c` | `ALH_FunctionalId__c`, `ALH_ExternalSystemID__c` |
| **Automation bypass** | `TEKCO_BypassSettings__c` hierarchy custom setting | not used at all |

Any other difference — a different set of objects and fields to anonymize — is expressed with
`TEKCO_AnonymizationFieldConfig__mdt` records, exactly as in a standard org.

### How the org is identified

`TEKCO_AnonymizationOrgConfigService.getConfig()` reads the running org's domain prefix and
queries `TEKCO_AnonymizationOrgConfig__mdt WHERE TEKCO_OrgDomain__c = :currentDomain`. The result
is cached for the transaction.

**When no record matches, the service falls back to the standard TEKCO defaults silently** — no
error, no warning, no log entry. A typo in `TEKCO_OrgDomain__c` therefore does not fail; it
produces an org that behaves as if it were standard. Whenever something looks inexplicably "not
configured", check this value first.

---

## 7. `TEKCO_AnonymizationOrgConfig__mdt` field reference

| Field | Required | Purpose | Portugal value |
|---|---|---|---|
| `TEKCO_OrgDomain__c` | Yes | Domain prefix this record applies to | `airliquidehomecare--preprod` |
| `TEKCO_BypassObjectApiName__c` | Optional | Hierarchy Custom Setting whose flags are raised during a run. **Blank = no bypass at all**; set = bypass through the named setting. Orgs with no config record default to `TEKCO_BypassSettings__c` | *(blank — no bypass)* |
| `TEKCO_FunctionalIdField__c` | Yes | Functional identifier field on anonymized records | `ALH_FunctionalId__c` |
| `TEKCO_BrandObjectApiName__c` | If brand is a lookup | Brand SObject. Blank = picklist mode | `ALH_Brand__c` |
| `TEKCO_BrandCodeField__c` | If brand object set | Field holding the brand code shown in the UI | `Name` |
| `TEKCO_BrandCountryField__c` | If brand object set | Field holding the country | `Country__c` |
| `TEKCO_BrandLookupFieldOnRecord__c` | If brand object set | Relationship field on anonymized records pointing at the brand | `ALH_Brand__r` |
| `TEKCO_ExternalIdFields__c` | Optional | Comma-separated external ID fields for this org | `ALH_ExternalSystemID__c` |
| `TEKCO_RecordCountryField__c` | Optional | Country field on anonymized records. A record with no brand field is filtered on it, by the countries of the selected brands. Blank = no country filter. Orgs with no config record use `TEKCO_Country__c` | `ALH_Country__c` |

`TEKCO_BrandLookupFieldOnRecord__c` is the **relationship** name (`__r`), because it is used for
cross-object traversal in SOQL. The code derives the `__c` form where it needs the field.

---

## 8. What the configuration drives at runtime

Useful when a value looks wrong and you need to know where it takes effect.

| Field | Where it acts |
|---|---|
| `TEKCO_BrandObjectApiName__c`, `TEKCO_BrandCodeField__c`, `TEKCO_BrandCountryField__c` | `TEKCO_AnonymizationController.getBrands()`, which populates the Brands multi-select, and `TEKCO_AnonymizationOrgConfigService.getCountriesForBrands()` |
| `TEKCO_BrandLookupFieldOnRecord__c` | `TEKCO_AnonymizationScopeQueryBuilder`, which builds the scope query for every phase and for the preview count — becomes `ALH_Brand__r.Name IN (...)` |
| `TEKCO_FunctionalIdField__c` | `TEKCO_AnonymizationPatternService`, third step of the identifier chain |
| `TEKCO_ExternalIdFields__c` | The By ID tab's external ID selector, **and** the identifier fallback below |
| `TEKCO_BypassObjectApiName__c` | `TEKCO_AnonymizationBypassService` — blank makes the service inert end to end; set, it raises and restores that setting's flags around the run |

> Scope queries live in one place now. Before the chain merge they were built inside each batch
> class, in two near-identical families; a fix landing on one and not its twin produced five
> separate defects. `TEKCO_AnonymizationScopeQueryBuilder` is the only place a scope query is
> written.

### The identifier resolution chain

Patterns that embed an identifier (`EMAIL_PLUS_EXTERNALID`, its `_SUBDOMAIN` variant, and
`NAME_FIRST_LETTER`) resolve it in this order:

1. The field named on the pattern record (`TEKCO_ExternalIdField__c`, normally `TEKCO_ExternalId__c`)
2. **The fields listed in this org's `TEKCO_ExternalIdFields__c`**
3. The functional ID field — `NAME_FIRST_LETTER` only
4. The Salesforce record Id, as a last resort

Step 2 is what lets a non-standard org key on its own identifier without any per-org pattern
record. Candidates are rejected unless they match `^[a-zA-Z0-9_\-]+$`, so an unsafe value degrades
to the next step rather than corrupting an email address.

Patterns naming `Id` outright — `EMAIL_PLUS_SFID`, `NAME_FIRST_LETTER_SFID` and the subdomain
variants — are excluded from step 2 by design: they mean the record Id and must never drift onto a
business identifier.

**A before/after sample tells you which step won.** If the values come out carrying Salesforce Ids
where you expected the org's external ID, step 2 did not fire — check `TEKCO_ExternalIdFields__c`
and that the field is populated on the sampled records.

---

## 9. Metadata the package tolerates being absent

Two objects belong to the wider TEKCO configuration and are **not** deployed by this package:

| Object | Used for | Behaviour when absent |
|---|---|---|
| `TEKCO_BypassSettings__c` | Raising automation bypass flags during a run | The bypass step is skipped entirely |
| `TEKCO_CountryBrandSetting__mdt` | Brand-to-country mapping in picklist brand mode | Country resolution returns nothing |

Both are reached **dynamically**, by API name behind a describe guard, so the package compiles and
deploys in orgs that do not own them.

> **Rule, not a preference:** never reintroduce a typed Apex reference to either object. Apex
> resolves those at compile time, so a branch that never executes at runtime is still enough to
> make the whole package undeployable in an org lacking the object. The runtime guards (a blank
> `TEKCO_BypassObjectApiName__c`, `usesBrandObject()`) do not protect against this.

---

## 10. Pattern authoring rule

`TEKCO_AnonymizationPatternService` dispatches with `switch on patternType` over **hard-coded
string literals**. A pattern's `DeveloperName` is a dispatch key, not a label.

A `TEKCO_AnonymizationPattern__mdt` record whose DeveloperName is not one of the recognised values
falls through to the implicit `REGEX` default. If it carries no `TEKCO_RegexFind__c` and no
`TEKCO_RegexReplace__c`, the value is returned **unchanged** — the field is not anonymized and the
run still reports `Success`.

**This is now detectable.** *Check Configuration* reports any pattern type used by an active field
config that has no active pattern record behind it. Before that button existed, nothing did, and
the only symptom was PII surviving a green run.

**Never create an org-specific copy of a pattern.** To adapt a pattern to an org, use
configuration: the identifier chain in section 8 already covers the common case. The recognised
DeveloperNames are listed in the header comment of `TEKCO_AnonymizationPatternService`.

---

## 11. Onboarding an org that has no config yet

One-time setup, before the deployment described in Part 1.

### Step 1 — Read the org domain prefix

```apex
System.debug(URL.getOrgDomainUrl().getHost().substringBefore('.'));
```

### Step 2 — Create the org config record

Add `anonymization/main/default/customMetadata/TEKCO_AnonymizationOrgConfig.<Name>.md-meta.xml`,
filling the fields from section 7. Use the value from step 1 verbatim.

### Step 3 — Create the field configs

One `TEKCO_AnonymizationFieldConfig__mdt` record per field to anonymize, naming the org's own
objects, fields and record types. Prefix the DeveloperNames (e.g. `ALH_`) so they are easy to
select in a manifest and never collide with the standard set.

### Step 4 — Supply any missing custom permissions

If the permission set grants custom permissions the org does not own, add their definitions to the
repository and to this org's manifest. A `CustomPermission` file is four lines; with no assignment
and no rule consulting it, an unused one is inert.

### Step 5 — Build the manifest

Create `anonymization/manifest/package-<Org>.xml` as a standalone package: Apex classes, LWC,
objects and layouts, permission set, tab and application, custom permissions, shared patterns,
this org's field configs, and its org config record. Keep it separate from `package.xml`.

### Step 6 — Deploy, then check the configuration

Follow Part 1, and make **Check Configuration** the first thing you do once the tab opens. On a
brand-new set of field configs it is the cheapest way to find the object and field names that did
not survive translation from the TEKCO schema.

---

## 12. Worked example — Portugal (ALH)

### Configuration

Record `ALH_Portugal`, in
`anonymization/main/default/customMetadata/TEKCO_AnonymizationOrgConfig.ALH_Portugal.md-meta.xml`:

| Field | Value |
|---|---|
| `TEKCO_OrgDomain__c` | `airliquidehomecare--preprod` |
| `TEKCO_FunctionalIdField__c` | `ALH_FunctionalId__c` |
| `TEKCO_BrandObjectApiName__c` | `ALH_Brand__c` |
| `TEKCO_BrandCodeField__c` | `Name` |
| `TEKCO_BrandCountryField__c` | `Country__c` |
| `TEKCO_BrandLookupFieldOnRecord__c` | `ALH_Brand__r` |
| `TEKCO_ExternalIdFields__c` | `ALH_ExternalSystemID__c` |
| `TEKCO_RecordCountryField__c` | `ALH_Country__c` |

`TEKCO_BypassObjectApiName__c` is deliberately blank: this org has no bypass custom setting, so
`TEKCO_AnonymizationBypassService` is inert end to end. One consequence worth knowing — **aborting
a job here has no side effect on bypass flags**, because none were ever raised.

### Field configs

67 records across 18 objects.

| Developer name | Object | Field | Record type | Pattern | History |
|---|---|---|---|---|---|
| `ALH_Patient_FirstName` | Account | `FirstName` | Patient | `NAME_FIRST_LETTER` | yes |
| `ALH_Patient_LastName` | Account | `LastName` | Patient | `NAME_FIRST_LETTER` | yes |
| `ALH_Patient_PersonEmail` | Account | `PersonEmail` | Patient | `EMAIL_PLUS_EXTERNALID` | yes |
| `ALH_Patient_PersonHomePhone` | Account | `PersonHomePhone` | Patient | `PHONE_MASK` | yes |
| `ALH_Patient_PersonMobilePhone` | Account | `PersonMobilePhone` | Patient | `PHONE_MASK` | yes |
| `ALH_Patient_PersonMailingStreet` | Account | `PersonMailingStreet` | Patient | `ADDRESS_STREET_RANDOM` | yes |
| `ALH_Patient_Description` | Account | `Description` | Patient | `LOREM_IPSUM` | yes |
| `ALH_Patient_SocialSecurityNumber` | Account | `ALH_SocialSecurityNumber__c` | Patient | `SSN_UNIQUE` | yes |
| `ALH_Prescriber_Email` | Account | `ALH_Email__c` | Prescriber | `EMAIL_PLUS_EXTERNALID` | yes |
| `ALH_Prescriber_PersonEmail` | Account | `PersonEmail` | Prescriber | `EMAIL_PLUS_EXTERNALID` | yes |
| `ALH_Prescriber_Phone` | Account | `Phone` | Prescriber | `PHONE_MASK` | yes |
| `ALH_Prescriber_PersonMobilePhone` | Account | `PersonMobilePhone` | Prescriber | `PHONE_MASK` | yes |
| `ALH_Prescriber_PersonMailingStreet` | Account | `PersonMailingStreet` | Prescriber | `ADDRESS_STREET_RANDOM` | yes |
| `ALH_HCI_Email` | Account | `ALH_Email__c` | Hospital | `EMAIL_PLUS_EXTERNALID` | yes |
| `ALH_HCI_Phone` | Account | `Phone` | Hospital | `PHONE_MASK` | yes |
| `ALH_HCI_FiscalNumber` | Account | `ALH_FiscalNumber__c` | Hospital | `CLEAR` | yes |
| `ALH_IndustriesBusiness_Email` | Contact | `Email` | IndustriesBusiness | `EMAIL_PLUS_EXTERNALID` | yes |
| `ALH_Case_Description` | Case | `Description` | — | `LOREM_IPSUM` | no |
| `ALH_Case_ContentDocument` | Case | — | — | `DELETE_CONTENT_DOCUMENT` | yes |
| `ALH_Address` | `ALH_Address__c` | `Street__c` | Patient_Address_Record_Type | `ADDRESS_STREET_RANDOM` | yes |
| `ALH_Prescription_ContentDocument` | `ALH_Prescription__c` | — | — | `DELETE_CONTENT_DOCUMENT` | yes |
| `ALH_Patient_HealthNumber` | Account | `ALH_HealthNumber__c` | Patient | `SSN_UNIQUE` | yes |
| `ALH_Prescriber_FirstName` | Account | `FirstName` | Prescriber | `NAME_FIRST_LETTER` | yes |
| `ALH_Prescriber_LastName` | Account | `LastName` | Prescriber | `NAME_FIRST_LETTER` | yes |
| `ALH_Prescriber_NationalIdCode` | Account | `ALH_NationalIdentificationCode__c` | Prescriber | `ZERO_MASK` | yes |
| `ALH_SalesContact_Email` | Contact | `Email` | ALH_SalesContact | `EMAIL_PLUS_SFID` | yes |
| `ALH_SalesContact_Phone` | Contact | `Phone` | ALH_SalesContact | `PHONE_MASK` | yes |
| `ALH_SalesContact_MobilePhone` | Contact | `MobilePhone` | ALH_SalesContact | `PHONE_MASK` | yes |
| `ALH_SalesContact_LastName` | Contact | `LastName` | ALH_SalesContact | `NAME_FIRST_LETTER_SFID` | yes |
| `ALH_Case_SuppliedEmail` | Case | `SuppliedEmail` | Standard | `EMAIL_PLUS_SFID` | yes |
| `ALH_Case_SuppliedName` | Case | `SuppliedName` | Standard | `NAME_FIRST_LETTER_SFID` | yes |
| `ALH_CaseComment_Body` | CaseComment | `CommentBody` | all | `LOREM_IPSUM` | no |
| `ALH_EmailMessage` | EmailMessage | `TextBody` (filter `ParentId != null`) | all | `EMAIL_MESSAGE_DELETE` | no |
| `ALH_Address_ShortStreet` | `ALH_Address__c` | `Short_Street_Field__c` | Patient_Address_Record_Type | `ADDRESS_STREET_RANDOM` | yes |
| `ALH_Address_Name` | `ALH_Address__c` | `Name` | Patient_Address_Record_Type | `ADDRESS_STREET_RANDOM` | yes |
| `ALH_Lead_PatientSSN` | Lead | `ALH_PatientSSN__c` | Patient | `SSN_UNIQUE` | yes |
| `ALH_Lead_LastName` | Lead | `LastName` | Patient | `NAME_FIRST_LETTER_SFID` | yes |
| `ALH_Lead_Phone` | Lead | `Phone` | Patient | `PHONE_MASK` | yes |
| `ALH_Lead_Description` | Lead | `Description` | Patient | `LOREM_IPSUM` | yes |
| `ALH_Bank_AccountNumber` | `ALH_BankInformation__c` | `BankAccountNumber__c` | all | `ZERO_MASK` | no |
| `ALH_Bank_Key` | `ALH_BankInformation__c` | `BankKey__c` | all | `ZERO_MASK` | no |
| `ALH_Bank_ControlKey` | `ALH_BankInformation__c` | `BankControlKey__c` | all | `ZERO_MASK` | no |
| `ALH_Bank_HolderName` | `ALH_BankInformation__c` | `BankHolderName__c` | all | `NAME_FIRST_LETTER_SFID` | no |
| `ALH_SMS_Mobile` | `Marketing_Cloud_SMS_Delivery_Info__c` | `Mobile__c` | all | `PHONE_MASK` | no |
| `ALH_SMS_MessageText` | `Marketing_Cloud_SMS_Delivery_Info__c` | `MessageText__c` | all | `CLEAR` | no |
| `ALH_Task_OdigoPhone` | Task | `OdigoCti__Phone_number__c` | StandardTask | `PHONE_MASK` | no |
| `ALH_Task_Description` | Task | `Description` | CarePlanTask, StandardTask | `LOREM_IPSUM` | no |
| `ALH_Event_Description` | Event | `Description` | ALH_SalesClosedCommercialVisitEvent, ALH_SalesCommercialVisitEvent, ALH_SalesEvent | `LOREM_IPSUM` | no |
| `ALH_Note_Body` | Note | `Body` | all | `LOREM_IPSUM` | no |
| `ALH_WorkOrder_Street` | WorkOrder | `Street` | ALH_LimitedAccessWorkOrder, ALH_StandardWorkOrder | `ADDRESS_STREET_RANDOM` | yes |
| `ALH_WorkOrder_Description` | WorkOrder | `Description` | all | `LOREM_IPSUM` | yes |
| `ALH_WorkOrder_InternalComment` | WorkOrder | `ALH_InternalComment__c` | all | `LOREM_IPSUM` | yes |
| `ALH_ServiceAppointment_Street` | ServiceAppointment | `Street` | ALH_StandardServiceAppointment | `ADDRESS_STREET_RANDOM` | yes |
| `ALH_ServiceAppointment_Description` | ServiceAppointment | `Description` | ALH_StandardServiceAppointment | `LOREM_IPSUM` | yes |
| `ALH_CandidatePatient_GivenName` | `HealthCloudGA__CandidatePatient__c` | `HealthCloudGA__GivenName1__c` | all | `NAME_FIRST_LETTER_SFID` | yes |
| `ALH_CandidatePatient_FamilyName` | `HealthCloudGA__CandidatePatient__c` | `HealthCloudGA__FamilyName1__c` | all | `NAME_FIRST_LETTER_SFID` | yes |
| `ALH_CandidatePatient_MRN` | `HealthCloudGA__CandidatePatient__c` | `HealthCloudGA__MedicalRecordNumber__c` | all | `ZERO_MASK` | yes |
| `ALH_CandidatePatient_Address` | `HealthCloudGA__CandidatePatient__c` | `HealthCloudGA__Address1Line1__c` | all | `ADDRESS_STREET_RANDOM` | yes |
| `ALH_CandidatePatient_Name` | `HealthCloudGA__CandidatePatient__c` | `HealthCloudGA__Name__c` | all | `LOREM_IPSUM` | yes |
| `ALH_EhrRelatedPerson_GivenName` | `HealthCloudGA__EhrRelatedPerson__c` | `HealthCloudGA__GivenName1__c` | all | `NAME_FIRST_LETTER_SFID` | yes |
| `ALH_EhrRelatedPerson_FamilyName` | `HealthCloudGA__EhrRelatedPerson__c` | `HealthCloudGA__FamilyName1__c` | all | `NAME_FIRST_LETTER_SFID` | yes |
| `ALH_User_FirstName` | User | `FirstName` | all | `NAME_FIRST_LETTER_SFID` | yes |
| `ALH_User_LastName` | User | `LastName` | all | `NAME_FIRST_LETTER_SFID` | yes |
| `ALH_User_Email` | User | `Email` | all | `EMAIL_PLUS_SFID` | yes |
| `ALH_User_Username` | User | `Username` | all | `EMAIL_PLUS_SFID_SUBDOMAIN` | yes |
| `ALH_User_Phone` | User | `Phone` | all | `PHONE_MASK` | yes |
| `ALH_User_MobilePhone` | User | `MobilePhone` | all | `PHONE_MASK` | yes |

The six `ALH_User_*` rules carry the same filter as the TEKCO User rules
(`Profile.UserLicense.Name like 'Customer Community%' AND (NOT Email LIKE '%airliquide.com%')`), so
only community users outside Air Liquide are anonymized. Internal and integration users are left
alone.

On User, `ALH_Brand__c` is a picklist (`VitalAire`, `GasOxmed`), not a lookup to the brand
object, so the brand selection does not apply to User: every user matching the filter is in scope,
and the preview says so ("Brand filter not applicable on: User"). To limit a run to one brand, add
the condition to the rules' additional filter, for example `AND ALH_Brand__c = 'VitalAire'`.

Child objects reach their patient through a parent lookup (for By ID): `AccountId` on Case, Task,
Event, WorkOrder and ServiceAppointment, `Parent.AccountId` on CaseComment and EmailMessage,
`Patient__c` on `ALH_Address__c` and `ALH_BankInformation__c`, `ParentId` on Note, and the Health
Cloud account lookups on the two `HealthCloudGA__*` objects. Contact, Lead, User and the SMS object
have no parent: By ID reaches them only through their own IDs.

Because `TEKCO_ExternalIdFields__c` is set, the five `EMAIL_PLUS_EXTERNALID` configs and the two
`NAME_FIRST_LETTER` configs key on `ALH_ExternalSystemID__c` — step 2 of the chain in section 8 —
rather than degrading to the Salesforce Id. A before/after sample on Account is the quickest way to
confirm it.

### What a run looks like

Field steps first, one per object carrying at least one field rule (Account, Contact, Case,
`ALH_Address__c`, Lead, User, EmailMessage and the others in the table above). Then one file-deletion step per `DELETE_CONTENT_DOCUMENT` config:
`ALH_Case_ContentDocument` and `ALH_Prescription_ContentDocument`. Then one history step per
object whose rules ask for history deletion.

They run one at a time, in that order, because anonymizing a tracked field *creates* the history
row the history step then has to delete. Reordering would leave the replaced PII in the history
table.

---

## 13. Troubleshooting

**The Brands list is empty.**
The domain in `TEKCO_OrgDomain__c` does not match the org (silent fallback — section 6), or
`TEKCO_BrandCodeField__c` / `TEKCO_BrandCountryField__c` do not match the real field API names on
the brand object. Check the domain first; it is by far the more common cause, and the most likely
one right after a sandbox refresh.

**Check Configuration reports objects or fields that do not exist.**
Field configs written against the TEKCO schema and not translated to this org's. Each one is
silently skipped at run time, so fix them before launching anything — the finding names the
config's DeveloperName.

**Deployment fails with `no CustomPermission named ... found`.**
The permission set grants a custom permission owned by another application that the target org does
not have. Ship the definition in this org's manifest — section 11, step 4.

**Deployment fails on a method that does not exist on a `TEKCO_` class.**
The org is at an older revision than the manifest assumes, and the manifest does not carry the
class that gained the method. Deploy the full org manifest rather than a hand-cut delta; closing
the dependency graph almost always pulls in the whole class set.

**`STORAGE_LIMIT_EXCEEDED` when launching a run.**
The org is at 100% data storage. `insert auditLog` runs *before* `Database.executeBatch()`, so the
run never starts. The launch service restores the bypass before rethrowing, so nothing is left
raised. Free space with a Bulk API **hard delete**, which bypasses the recycle bin — an ordinary
delete frees nothing until the bin is emptied. Anonymization cannot free storage itself: it
performs updates, not deletes.

**The launch is refused: "a run is already in progress".**
Another run is genuinely in flight — the guard corroborates the audit log against the real
`AsyncApexJob` status, so this is not a stale log. Wait for it. If you are certain nothing is
running, check for a log inserted in the last 5 minutes whose batch never started; past that
window it is treated as stale and stops blocking.

**Fields come through a run unchanged, yet the status is Success.**
Three possible causes, in order of likelihood: the pattern's DeveloperName is not recognised and
fell through to `REGEX` with no regex configured (section 10); the field config names an object or
field that does not exist here; or an additional filter narrowed the scope more than intended.
*Check Configuration* catches the first two. The third is only visible in the scope preview.
Compare field values before and after — do not rely on the run status.

**Anonymized e-mails carry Salesforce Ids instead of the org's external ID.**
`TEKCO_ExternalIdFields__c` is unset, names the wrong field, or the field is blank on those
records — the chain fell through to step 4. Section 8.

**An error toast with no usable message.**
The exception may come from the Lightning container rather than from Apex — a stack made entirely
of `aura_prod.js` frames is platform noise, not a tool failure. Confirm with a debug log: no
`EXCEPTION_THROWN` or `FATAL_ERROR` means Apex raised nothing.

**Children not resolved in By ID mode.**
`TEKCO_ParentObjectApiName__c` must be the exact parent SObject API name, and
`TEKCO_ParentLookupFieldApiName__c` the lookup field's API name (`AccountId`, not `Account`).
