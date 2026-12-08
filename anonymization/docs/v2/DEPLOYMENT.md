# Data Anonymization: Deployment

How to deploy the tool to a standard TEKCO org. For an org that does not follow the TEKCO schema
conventions (Portugal, for example), follow [`DEPLOYMENT_NON_STANDARD_ORG.md`](DEPLOYMENT_NON_STANDARD_ORG.md)
instead.

Related pages:

- [`USAGE.md`](USAGE.md): how to use the tool once it is deployed.
- [`CONFIGURATION.md`](CONFIGURATION.md): patterns, field rules, and how to add or change a rule.
- [`SOLUTION_AND_ARCHITECTURE.md`](SOLUTION_AND_ARCHITECTURE.md): how the tool is built.

## At a glance

| # | Step | When |
|---|---|---|
| 1 | Prerequisites | Once, then after each refresh |
| 2 | Deploy the package | Each deployment |
| 3 | Post-deployment steps | Each deployment |
| 4 | Sandbox refresh checklist | After each refresh |
| 5 | Open the interface | Each deployment |

## 1. Prerequisites

### The org must be a sandbox

Every entry point calls `TEKCO_AnonymizationOrgConfigService.assertIsSandbox()`, and every batch
checks it again in `start()`. You can deploy to production, but nothing can be launched there.

### Enable Delete Field History

Deleting field history needs a permission that Salesforce does not enable by default. Without it,
history rows stay in place, even on fields where `TEKCO_DeleteHistory__c` is checked, and nothing
warns you.

1. **Setup > User Interface**: check **Enable "Delete Field History" User Permission**, then Save.
2. **Setup > Permission Sets > TEKCO Anonymization Admin > System Permissions**: enable
   **Delete Field History**, then Save.

Do both again after each sandbox refresh.

### The org needs free data storage

A run starts by inserting an audit log record. If data storage is full, that insert fails with
`STORAGE_LIMIT_EXCEEDED` and the run does not start (the bypass is put back first). To free space,
use a Bulk API **hard delete**: a normal delete frees nothing until the recycle bin is emptied.
The tool cannot free space itself, because it updates records instead of deleting them.

## 2. Deploying the package

```bash
sf project deploy start --manifest anonymization/manifest/package.xml --target-org <alias>
```

## 3. Post-deployment steps

### Step 1: Assign the permission set

Give **TEKCO Anonymization Admin** to every user who needs the tool
(**Setup > Users > Permission Set Assignments**). It grants the `TEKCO_AnonymizeData` custom
permission. Without it, the interface does not load.

### Step 2: Add the tab to the app

**Setup > App Manager**, edit the Lightning app (for example **Run Teams Tools**),
**Navigation Items**, add **TEKCO Data Anonymization**, then Save.

### Step 3: Enable Delete Field History

Both parts, as described in section 1.

### Step 4: Check the configuration

Open the tool and click **Check Configuration** ([`USAGE.md`](USAGE.md), section 1). It is the quickest way to confirm the
deployment worked, and the only way to find a rule that points to an object or field missing
from this org.

## 4. Sandbox refresh checklist

A refresh brings the org back to the production state. After each one:

- [ ] Redeploy: `sf project deploy start --manifest anonymization/manifest/package.xml --target-org <alias>`
- [ ] Assign the **TEKCO Anonymization Admin** permission set again.
- [ ] Enable **Delete Field History** again, at org level and on the permission set.
- [ ] Check that the tab is in the app.
- [ ] Click **Check Configuration**. It must come back clean.
- [ ] Run **Preview Scope** and look at a **before/after sample** for at least one object before
      launching anything.

## 5. Opening the interface

The tool is on the **TEKCO Data Anonymization** tab.

You need the **TEKCO Anonymize Data** custom permission. Without it, the page shows a red banner
and nothing else. Every server endpoint checks it too, including the read-only ones, because they
read personal data from many objects.

The page has two tabs:

- **By Criteria**: anonymize by brand, object and record type.
- **By ID (DataMig)**: anonymize a list of record IDs or external IDs.

Both use the same engine. Only the way the records are selected differs.
