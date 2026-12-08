# Anonymization - Documentation

Written against the current architecture: one batch chain for both modes, the launch service,
the guard and the config selector, the configuration health check, the before/after sample, the
concurrent-run refusal, and the scheduler.

| Document | Read it for |
|---|---|
| [`DEPLOYMENT.md`](DEPLOYMENT.md) | Deploying to a standard TEKCO org |
| [`USAGE.md`](USAGE.md) | Using the tool day to day: scope, preview, launch, monitoring, By ID, limitations |
| [`MONITORING.md`](MONITORING.md) | SOQL to follow a run: jobs per step, audit log, bypass, what a run left behind |
| [`CONFIGURATION.md`](CONFIGURATION.md) | Patterns and field rules: what is anonymized, how, and how to add a rule |
| [`DEPLOYMENT_NON_STANDARD_ORG.md`](DEPLOYMENT_NON_STANDARD_ORG.md) | An org that does not follow the TEKCO schema. Portugal (ALH) is the example |
| [`SOLUTION_AND_ARCHITECTURE.md`](SOLUTION_AND_ARCHITECTURE.md) | How the tool is built, and where to make a change |
| [`TEST_PLAN.md`](TEST_PLAN.md) | Validating a deployment by hand in a sandbox: 70 cases, and the six that matter most |

The files directly under `anonymization/docs/` are the **previous** set. They describe classes
that no longer exist (`TEKCO_AnonymizationBatch`, `TEKCO_AnonymizationByIdBatch`,
`TEKCO_ContentDocumentByIdBatch`, `TEKCO_FieldHistoryByIdBatch`,
`TEKCO_AnonymizationBatchUtils`) and a deployment that would fail. Keep them for history; do
not follow them.
