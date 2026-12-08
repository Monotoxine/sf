# Anonymization - Non-Standard Org

Use this page for an org that does not follow the TEKCO schema. Portugal (ALH) is the example
throughout, but nothing here is specific to Portugal.

It replaces `DEPLOYMENT.md` (sections 1 to 5). Everything else (checking the configuration,
previewing, launching, monitoring, writing rules) works the same way: see `USAGE.md` and
`CONFIGURATION.md`.

## 1. What makes an org non-standard

The same code runs everywhere. The differences are handled by configuration only: never fork the
code for an org.

| | Standard TEKCO org | Portugal |
|---|---|---|
| Brand | `TEKCO_Brand__c` picklist | Lookup to the `ALH_Brand__c` object |
| Identifiers | `TEKCO_FunctionalId__c`, `TEKCO_ExternalId__c` | `ALH_FunctionalId__c`, `ALH_ExternalSystemID__c` |
| Country of a record | `TEKCO_Country__c` | `ALH_Country__c` |
| Automation bypass | `TEKCO_BypassSettings__c` | None |
| Field rules | Standard set | Its own `ALH_*` rules |

These settings live in one `TEKCO_AnonymizationOrgConfig__mdt` record per org (section 6). The
tool finds the record by the org's domain prefix. **If no record matches, nothing fails: the org
silently behaves like a standard TEKCO org** (empty brand list, wrong identifiers). When something
looks "not configured", check the domain first.

## 2. Before deploying

Everything in `DEPLOYMENT.md` section 1 still applies (sandbox only, Delete Field History, free
data storage). In addition:

- **The org config record exists and its domain matches.** Read the domain prefix in Developer
  Console > Execute Anonymous:

  ```apex
  System.debug(URL.getOrgDomainUrl().getHost().substringBefore('.'));
  ```

  It must equal `TEKCO_OrgDomain__c` on the record. For a new org, follow section 8 first.
- **Every custom permission of the permission set exists in the org.** Otherwise the deployment
  fails with `no CustomPermission named ... found`. Portugal uses its own permission set,
  `TEKCO_AnonymizationAdmin_PT`, without the two CXFCO custom permissions it does not have.
- **No run is in progress.** Deploying while a run is in progress kills it and leaves the bypass on:

  ```sql
  SELECT Id, Status, ApexClass.Name FROM AsyncApexJob
  WHERE Status IN ('Queued','Processing','Preparing','Holding') AND ApexClass.Name LIKE 'TEKCO_%'
  ```

## 3. Deploying

Each non-standard org has its own manifest. For Portugal:

```bash
sf project deploy start --manifest anonymization/manifest/package-architecture-v2-Portugal.xml --target-org <alias>
```

Never deploy the TEKCO package to this org: its field rules name objects and fields that do not
exist here. The org manifest contains everything: Apex, LWC, objects, permission set, app and tab,
patterns, this org's field rules and its org config record.

The deployment **overwrites** the org's `ALH_*` records of the same name. If someone changed them
in Setup, retrieve them first.

**Upgrading from the old version (v1).** The old version has five batch classes, three fields and
a permission set that v2 no longer uses. Remove them in the same deployment:

1. Remove every assignment of `TEKCO_AnonymizationAdmin` (Setup > Permission Sets >
   TEKCO Anonymization Admin > Manage Assignments). An assigned permission set cannot be deleted,
   and the whole deployment would roll back.
2. Deploy with the destructive manifest (try `--dry-run` first):

   ```bash
   sf project deploy start \
       --manifest anonymization/manifest/package-architecture-v2-Portugal.xml \
       --post-destructive-changes anonymization/manifest/destructiveChanges-architecture-v2-Portugal.xml \
       --ignore-warnings --test-level NoTestRun --target-org <alias>
   ```

3. Assign `TEKCO_AnonymizationAdmin_PT` (next section).

The test classes are not in the Portugal manifest: they are written for the TEKCO schema and do
not compile there. A sandbox does not need them to deploy.

## 4. After deploying

1. **Assign the permission set**: Setup > Users > Permission Set Assignments. In Portugal,
   **TEKCO Anonymization Admin PT**.
2. **Open the tool.** Portugal has its own app, **Data Anonymization**, which already contains the
   tab. Otherwise add the **TEKCO Data Anonymization** tab to an app (Setup > App Manager >
   Navigation Items).
3. **Enable Delete Field History**, at org level (Setup > User Interface) and on the permission set
   (System Permissions).
4. **Check, in this order**, and stop at the first failure:
   1. The tab opens: the permission is granted.
   2. **Check Configuration** is clean: every object, field, pattern and filter exists in this org.
      This is the most useful check here, because a rule copied from the TEKCO schema is skipped
      in silence at run time.
   3. The **Brands** list is filled: the domain matched.
   4. **Preview Scope** gives plausible counts.
   5. A **before/after sample** shows this org's identifiers (`ALH_ExternalSystemID__c`), not
      Salesforce Ids.

## 5. After each sandbox refresh

A refresh brings back the production state, and **the domain prefix changes with the sandbox
name**. This is the step most often missed: with a stale domain, the org looks deployed but behaves
like a standard one.

- [ ] Read the new domain prefix (section 2) and update `TEKCO_OrgDomain__c` if it changed. Commit it.
- [ ] Redeploy the org manifest.
- [ ] Assign the permission set again.
- [ ] Enable Delete Field History again, org level and permission set.
- [ ] Check that the Brands list is filled.
- [ ] Click Check Configuration: it must be clean.
- [ ] Run Preview Scope and look at a before/after sample before launching anything.

## 6. Org config fields

| Field | Purpose | Portugal |
|---|---|---|
| `TEKCO_OrgDomain__c` | Domain prefix this record applies to. Required. | `airliquidehomecare--preprod` |
| `TEKCO_FunctionalIdField__c` | Functional ID field on records, used by `NAME_FIRST_LETTER`. Required. | `ALH_FunctionalId__c` |
| `TEKCO_ExternalIdFields__c` | External ID fields, comma-separated. Used by the identifier patterns and the By ID external ID mode. | `ALH_ExternalSystemID__c` |
| `TEKCO_BrandObjectApiName__c` | Brand object, when the brand is a lookup. Empty means the `TEKCO_Brand__c` picklist. | `ALH_Brand__c` |
| `TEKCO_BrandCodeField__c` | Brand object field shown in the Brands list and matched by the filter. | `Name` |
| `TEKCO_BrandCountryField__c` | Brand object field holding the brand's country. | `Country__c` |
| `TEKCO_BrandLookupFieldOnRecord__c` | Relationship name (`__r`) from a record to the brand object. A field with this name that is not a lookup to the brand object is ignored. | `ALH_Brand__r` |
| `TEKCO_RecordCountryField__c` | Country field on records. A record with no brand field is filtered on it, by the countries of the selected brands. Empty means no country filter. | `ALH_Country__c` |
| `TEKCO_BypassObjectApiName__c` | Custom setting whose checkboxes are switched on during a run. Empty means no bypass. | *(empty)* |

An org with no config record uses the TEKCO values: `TEKCO_FunctionalId__c`, the three TEKCO
external ID fields, the `TEKCO_Brand__c` picklist, `TEKCO_Country__c` and `TEKCO_BypassSettings__c`.

How the brand filter uses these fields, object by object, is described in `USAGE.md`, section 2.

**Identifiers.** `EMAIL_PLUS_EXTERNALID` and `NAME_FIRST_LETTER` take the first value they find:
the field named on the pattern record, then the fields of `TEKCO_ExternalIdFields__c`, then the
functional ID (`NAME_FIRST_LETTER` only), then the Salesforce Id. If a sample shows Salesforce Ids,
`TEKCO_ExternalIdFields__c` is wrong or the field is empty on those records. The `*_SFID` patterns
always use the Salesforce Id.

## 7. Rules for developers

- **Do not reference `TEKCO_BypassSettings__c` or `TEKCO_CountryBrandSetting__mdt` by type in
  Apex.** Portugal has neither. The code reaches them by name only. A typed reference breaks the
  deployment in such an org, even in code that never runs.
- **Pattern names are keys, not labels.** A pattern whose DeveloperName the code does not know, and
  that has no regex, leaves the value unchanged on a run that still says `Success`. Never copy a
  pattern for one org: use the org config instead. Check Configuration reports unknown pattern
  names.

## 8. Setting up a new org

1. Read the domain prefix (section 2).
2. Create `customMetadata/TEKCO_AnonymizationOrgConfig.<Name>.md-meta.xml` with the fields of
   section 6.
3. Create the field rules, one `TEKCO_AnonymizationFieldConfig__mdt` record per field, with a
   prefix of your own (like `ALH_`) so they never mix with the standard set.
4. If the permission set grants custom permissions the org does not have, give the org its own
   permission set without them, or add their definitions to the manifest.
5. Create `manifest/package-architecture-v2-<Org>.xml`, based on the Portugal one, with this org's
   field rules and config record.
6. Deploy (section 3), then run Check Configuration first: it finds the object and field names that
   do not exist in this org.

## 9. Portugal

Org config `ALH_Portugal`: values in section 6. There is no bypass in this org, so aborting a job
leaves no checkbox switched on.

67 field rules over 18 objects:

| Rule | Object | Field | Record types | Pattern | History |
|---|---|---|---|---|---|
| `ALH_Patient_FirstName` | Account | `FirstName` | Patient | `NAME_FIRST_LETTER` | yes |
| `ALH_Patient_LastName` | Account | `LastName` | Patient | `NAME_FIRST_LETTER` | yes |
| `ALH_Patient_PersonEmail` | Account | `PersonEmail` | Patient | `EMAIL_PLUS_EXTERNALID` | yes |
| `ALH_Patient_PersonHomePhone` | Account | `PersonHomePhone` | Patient | `PHONE_MASK` | yes |
| `ALH_Patient_PersonMobilePhone` | Account | `PersonMobilePhone` | Patient | `PHONE_MASK` | yes |
| `ALH_Patient_PersonMailingStreet` | Account | `PersonMailingStreet` | Patient | `ADDRESS_STREET_RANDOM` | yes |
| `ALH_Patient_Description` | Account | `Description` | Patient | `LOREM_IPSUM` | yes |
| `ALH_Patient_SocialSecurityNumber` | Account | `ALH_SocialSecurityNumber__c` | Patient | `SSN_UNIQUE` | yes |
| `ALH_Patient_HealthNumber` | Account | `ALH_HealthNumber__c` | Patient | `SSN_UNIQUE` | yes |
| `ALH_Prescriber_FirstName` | Account | `FirstName` | Prescriber | `NAME_FIRST_LETTER` | yes |
| `ALH_Prescriber_LastName` | Account | `LastName` | Prescriber | `NAME_FIRST_LETTER` | yes |
| `ALH_Prescriber_Email` | Account | `ALH_Email__c` | Prescriber | `EMAIL_PLUS_EXTERNALID` | yes |
| `ALH_Prescriber_PersonEmail` | Account | `PersonEmail` | Prescriber | `EMAIL_PLUS_EXTERNALID` | yes |
| `ALH_Prescriber_Phone` | Account | `Phone` | Prescriber | `PHONE_MASK` | yes |
| `ALH_Prescriber_PersonMobilePhone` | Account | `PersonMobilePhone` | Prescriber | `PHONE_MASK` | yes |
| `ALH_Prescriber_PersonMailingStreet` | Account | `PersonMailingStreet` | Prescriber | `ADDRESS_STREET_RANDOM` | yes |
| `ALH_Prescriber_NationalIdCode` | Account | `ALH_NationalIdentificationCode__c` | Prescriber | `ZERO_MASK` | yes |
| `ALH_HCI_Email` | Account | `ALH_Email__c` | Hospital | `EMAIL_PLUS_EXTERNALID` | yes |
| `ALH_HCI_Phone` | Account | `Phone` | Hospital | `PHONE_MASK` | yes |
| `ALH_HCI_FiscalNumber` | Account | `ALH_FiscalNumber__c` | Hospital | `CLEAR` | yes |
| `ALH_IndustriesBusiness_Email` | Contact | `Email` | IndustriesBusiness | `EMAIL_PLUS_EXTERNALID` | yes |
| `ALH_SalesContact_Email` | Contact | `Email` | ALH_SalesContact | `EMAIL_PLUS_SFID` | yes |
| `ALH_SalesContact_Phone` | Contact | `Phone` | ALH_SalesContact | `PHONE_MASK` | yes |
| `ALH_SalesContact_MobilePhone` | Contact | `MobilePhone` | ALH_SalesContact | `PHONE_MASK` | yes |
| `ALH_SalesContact_LastName` | Contact | `LastName` | ALH_SalesContact | `NAME_FIRST_LETTER_SFID` | yes |
| `ALH_Lead_PatientSSN` | Lead | `ALH_PatientSSN__c` | Patient | `SSN_UNIQUE` | yes |
| `ALH_Lead_LastName` | Lead | `LastName` | Patient | `NAME_FIRST_LETTER_SFID` | yes |
| `ALH_Lead_Phone` | Lead | `Phone` | Patient | `PHONE_MASK` | yes |
| `ALH_Lead_Description` | Lead | `Description` | Patient | `LOREM_IPSUM` | yes |
| `ALH_Address` | `ALH_Address__c` | `Street__c` | Patient_Address_Record_Type | `ADDRESS_STREET_RANDOM` | yes |
| `ALH_Address_ShortStreet` | `ALH_Address__c` | `Short_Street_Field__c` | Patient_Address_Record_Type | `ADDRESS_STREET_RANDOM` | yes |
| `ALH_Address_Name` | `ALH_Address__c` | `Name` | Patient_Address_Record_Type | `ADDRESS_STREET_RANDOM` | yes |
| `ALH_Case_Description` | Case | `Description` | all | `LOREM_IPSUM` | no |
| `ALH_Case_SuppliedEmail` | Case | `SuppliedEmail` | all | `EMAIL_PLUS_SFID` | yes |
| `ALH_Case_SuppliedName` | Case | `SuppliedName` | all | `NAME_FIRST_LETTER_SFID` | yes |
| `ALH_Case_ContentDocument` | Case | files | all | `DELETE_CONTENT_DOCUMENT` | yes |
| `ALH_CaseComment_Body` | CaseComment | `CommentBody` | all | `LOREM_IPSUM` | no |
| `ALH_EmailMessage` | EmailMessage | whole email (filter `ParentId != null`) | all | `EMAIL_MESSAGE_DELETE` | no |
| `ALH_Prescription_ContentDocument` | `ALH_Prescription__c` | files | all | `DELETE_CONTENT_DOCUMENT` | yes |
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
| `ALH_WorkOrder_Street` | WorkOrder | `Street` | all | `ADDRESS_STREET_RANDOM` | yes |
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

Good to know:

- **Users.** The `ALH_User_*` rules only take community users outside Air Liquide (filter
  `Profile.UserLicense.Name like 'Customer Community%' AND (NOT Email LIKE '%airliquide.com%')`).
  User has no brand lookup (`ALH_Brand__c` is a picklist there), so when a brand is selected, users
  are filtered by `ALH_Country__c`. Both brands are `PT`, so this gives the Portuguese users
  whatever the brand. To target one brand, add `AND ALH_Brand__c = 'VitalAire'` to the rules'
  filter.
- **Objects without brand or country** (Case, WorkOrder, ALH_Address__c, Bank, SMS and others) are
  processed in full whatever the brand. Preview Scope lists them.
- **By ID** reaches child objects through their patient: `AccountId` (Case, Task, Event, WorkOrder,
  ServiceAppointment), `Parent.AccountId` (CaseComment, EmailMessage), `Patient__c` (ALH_Address__c,
  Bank), `ParentId` (Note), and the Health Cloud account lookups. Contact, Lead, User and SMS are
  only reached through their own IDs.

## 10. Troubleshooting

| Symptom | Cause and fix |
|---|---|
| The Brands list is empty | The domain does not match `TEKCO_OrgDomain__c` (most often after a refresh), or `TEKCO_BrandCodeField__c` / `TEKCO_BrandCountryField__c` do not exist on the brand object. |
| Check Configuration reports missing objects or fields | Rules written for the TEKCO schema. Fix them before any run: they are skipped in silence. |
| Deployment fails: `no CustomPermission named ... found` | The permission set grants a custom permission the org does not have (section 8, step 4). |
| Deployment fails on a method missing from a `TEKCO_` class | The org is on an older version. Deploy the full org manifest, not a partial one. |
| `STORAGE_LIMIT_EXCEEDED` at launch | Data storage is full. Free space with a Bulk API hard delete; a normal delete frees nothing until the recycle bin is emptied. |
| "A run is already in progress" | Another run really is in progress. A log created in the last 5 minutes whose job has not started also counts; after that it stops blocking. |
| A field is unchanged after a `Success` run | Unknown pattern name, missing object or field (Check Configuration finds both), or a filter narrower than intended (look at Preview Scope). |
| Emails or names carry Salesforce Ids | `TEKCO_ExternalIdFields__c` is wrong, or the field is empty on those records. |
| By ID finds no children | `TEKCO_ParentLookupFieldApiName__c` must be the lookup field (`AccountId`, not `Account`) and `TEKCO_ParentObjectApiName__c` the exact parent object. |
