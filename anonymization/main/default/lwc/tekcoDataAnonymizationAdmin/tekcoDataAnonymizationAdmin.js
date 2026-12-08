import { LightningElement, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import hasAnonymizePermission from '@salesforce/customPermission/TEKCO_AnonymizeData';

import getBrands          from '@salesforce/apex/TEKCO_AnonymizationController.getBrands';
import getObjects         from '@salesforce/apex/TEKCO_AnonymizationController.getObjects';
import getRecordTypes     from '@salesforce/apex/TEKCO_AnonymizationController.getRecordTypes';
import getFieldConfigs    from '@salesforce/apex/TEKCO_AnonymizationController.getFieldConfigs';
import getPreviewCounts   from '@salesforce/apex/TEKCO_AnonymizationController.getPreviewCounts';
import getAuditLogs       from '@salesforce/apex/TEKCO_AnonymizationController.getAuditLogs';
import recoverAbandonedRuns from '@salesforce/apex/TEKCO_AnonymizationController.recoverAbandonedRuns';
import getConfigHealth    from '@salesforce/apex/TEKCO_AnonymizationController.getConfigHealth';
import startAnonymization from '@salesforce/apex/TEKCO_AnonymizationController.startAnonymization';
import previewSample      from '@salesforce/apex/TEKCO_AnonymizationController.previewSample';

import resolveIds                  from '@salesforce/apex/TEKCO_AnonymizationByIdController.resolveIds';
import startAnonymizationByIds     from '@salesforce/apex/TEKCO_AnonymizationByIdController.startAnonymizationByIds';
import getAuditLogsByid            from '@salesforce/apex/TEKCO_AnonymizationByIdController.getAuditLogsByid';
import getExternalIdFieldsForObject from '@salesforce/apex/TEKCO_AnonymizationByIdController.getExternalIdFieldsForObject';
import getDirectObjects              from '@salesforce/apex/TEKCO_AnonymizationByIdController.getDirectObjects';
import previewSampleByIds           from '@salesforce/apex/TEKCO_AnonymizationByIdController.previewSampleByIds';

const AUDIT_POLL_INTERVAL_MS = 5000;
const PREVIEW_CALL_SPACING_MS = 50;

function extractErrorMessage(err) {
    if (!err) return 'Unknown error';
    if (typeof err === 'string') return err;
    const body = err.body ?? err;
    if (Array.isArray(body)) {
        const joined = body.map(e => e?.message).filter(Boolean).join(', ');
        if (joined) return joined;
    }
    return body?.message
        ?? err.message
        ?? body?.pageErrors?.[0]?.message
        ?? JSON.stringify(err);
}

function buildDeleteStatsLine(docs, hist) {
    const parts = [];
    if (docs > 0)  parts.push(`${docs} docs`);
    if (hist > 0)  parts.push(`${hist} hist.`);
    return parts.length ? parts.join(' · ') + ' deleted' : null;
}

function recordTypesOf(cfg) {
    return (cfg && cfg.recordTypes) || [];
}

function mapAuditLog(log) {
    return {
        ...log,
        statusClass:    computeStatusBadgeClass(log.TEKCO_Status__c),
        startFormatted: log.TEKCO_StartTime__c ? new Date(log.TEKCO_StartTime__c).toLocaleString() : '—',
        statsLine1:     `${log.TEKCO_RecordsProcessed__c ?? 0} processed`,
        statsLine2:     buildDeleteStatsLine(log.TEKCO_DocumentsDeleted__c ?? 0, log.TEKCO_HistoryRecordsDeleted__c ?? 0)
    };
}

function computeStatusBadgeClass(status) {
    const map = { 'Success': 'badge badge-success', 'Running': 'badge badge-running', 'Partial': 'badge badge-partial', 'Failed': 'badge badge-failed', 'Refused': 'badge badge-failed', 'Aborted': 'badge badge-failed' };
    return map[status] || 'badge';
}

function filterFieldConfigs(configs, filterText, filterRecordType, selectedRecordTypes) {
    let result = configs || [];
    if (selectedRecordTypes && selectedRecordTypes.length > 0) {
        const selectedSet = new Set(selectedRecordTypes);
        result = result.filter(c => {
            const covered = recordTypesOf(c);
            return covered.length === 0 || covered.some(rt => selectedSet.has(rt));
        });
    }
    if (filterText) {
        const q = filterText.toLowerCase();
        result = result.filter(c => c.fieldApiName.toLowerCase().includes(q));
    }
    if (filterRecordType && filterRecordType !== '_all_') {
        const isBlank = filterRecordType === '_blank_';
        result = result.filter(c => isBlank
            ? recordTypesOf(c).length === 0
            : recordTypesOf(c).includes(filterRecordType));
    }
    return result;
}

function recordTypeFilterOptions(configs) {
    const seen = new Set();
    const options = [{ label: 'All Record Types', value: '_all_' }];
    (configs || []).forEach(c => {
        const covered = [...recordTypesOf(c)];
        if (covered.length === 0) covered.push('');
        covered.forEach(rt => {
            if (seen.has(rt)) return;
            seen.add(rt);
            options.push({ label: rt || '(none)', value: rt || '_blank_' });
        });
    });
    return options;
}

function groupByObject(configs) {
    const groupMap = {};
    configs.forEach(cfg => {
        if (!groupMap[cfg.objectApiName]) {
            groupMap[cfg.objectApiName] = { objectApiName: cfg.objectApiName, fields: [] };
        }
        groupMap[cfg.objectApiName].fields.push(cfg);
    });
    return Object.values(groupMap);
}

function setOnVisible(configs, visibleConfigs, changes, onlyConfiguredHistory) {
    const visible = new Set(visibleConfigs.map(c => c.configKey));
    return configs.map(cfg => visible.has(cfg.configKey) && (!onlyConfiguredHistory || cfg.originalDeleteHistory)
        ? { ...cfg, ...changes } : cfg);
}

function setOne(configs, configKey, changes) {
    return configs.map(cfg => cfg.configKey === configKey ? { ...cfg, ...changes } : cfg);
}

function exclusionsOf(configs) {
    return {
        excluded:  configs.filter(c => !c.enabled).map(c => c.configKey),
        noHistory: configs.filter(c => c.enabled && c.originalDeleteHistory && !c.deleteHistory && !c.isContentDoc).map(c => c.configKey)
    };
}

const SAMPLE_SIZE = 1;

function rememberChoices(configs, untickedKeys, historyOffKeys) {
    configs.forEach(cfg => {
        if (cfg.enabled) untickedKeys.delete(cfg.configKey);
        else untickedKeys.add(cfg.configKey);
        if (cfg.originalDeleteHistory) {
            if (cfg.deleteHistory) historyOffKeys.delete(cfg.configKey);
            else historyOffKeys.add(cfg.configKey);
        }
    });
}

function mapFieldConfig(cfg, untickedKeys, historyOffKeys) {
    return {
        ...cfg,
        recordTypeLabel:       recordTypesOf(cfg).join(', '),
        enabled:               !untickedKeys.has(cfg.configKey),
        deleteHistory:         cfg.deleteHistory === true && !historyOffKeys.has(cfg.configKey),
        originalDeleteHistory: cfg.deleteHistory === true
    };
}

function mapSampleResult(result) {
    const rows = (result.rows || []).map((r, index) => ({
        ...r,
        key:        `${r.recordId}.${r.fieldApiName}.${index}`,
        beforeValue: r.beforeValue === '' ? '(empty)' : r.beforeValue,
        afterValue:  r.afterValue  === '' ? '(empty)' : r.afterValue
    }));

    const parts = [`${result.recordsSampled} record(s) sampled`];
    if (result.recordsChanged   > 0) parts.push(`${result.recordsChanged} would change`);
    if (result.recordsUnchanged > 0) parts.push(`${result.recordsUnchanged} unchanged`);
    if (result.recordsToDelete  > 0) parts.push(`${result.recordsToDelete} would be deleted`);

    return {
        rows,
        summary:  parts.join(' · '),
        warnings: result.warnings || []
    };
}

const RESOLVE_MODE_OPTIONS = [
    { label: 'Salesforce ID',  value: 'SF_ID' },
    { label: 'External ID',    value: 'EXTERNAL_ID' }
];

export default class TekcoDataAnonymizationAdmin extends LightningElement {

    hasPermission = hasAnonymizePermission;

    @track selectedBrands      = [];
    @track selectedObjects     = [];
    @track selectedRecordTypes = [];

    @track brandOptions      = [];
    @track objectOptions     = [];
    @track recordTypeOptions = [];

    @track fieldConfigs    = [];
    @track previewByObject = [];
    @track auditLogs       = [];

    @track fieldFilterText = '';
    @track fieldFilterRT   = '_all_';

    @track isLoading        = false;
    @track isLoadingPreview = false;
    @track isRunning        = false;
    @track errorMessage     = '';
    @track previewNote      = null;
    @track brandScopeNotes  = [];

    @track showConfirmPanel    = false;
    @track confirmSummaryLines = [];

    _pendingExcludedFields        = [];
    _pendingDisabledHistoryFields = [];
    _untickedKeys                 = new Set();
    _historyOffKeys               = new Set();
    _byIdUntickedKeys             = new Set();
    _byIdHistoryOffKeys           = new Set();
    _timers       = {};
    _previewRun   = 0;

    @track configFindings   = [];
    @track configChecked    = false;
    @track isCheckingConfig = false;

    @track sampleObjectOptions = [];
    @track sampleObject        = '';
    @track sampleRows          = [];
    @track sampleSummary       = null;
    @track sampleWarnings      = [];
    @track isLoadingSample     = false;

    @track byIdFieldFilterText = '';
    @track byIdFieldFilterRT   = '_all_';

    @track byIdRawInput              = '';
    @track byIdResolveMode           = 'SF_ID';
    @track byIdTargetObject          = '';
    @track byIdExternalIdField       = '';
    @track byIdExternalIdFieldOptions = [];
    @track byIdDirectObjectOptions   = [];
    @track byIdResolveResult         = null;
    @track byIdFieldConfigs          = [];      
    @track isByIdResolving           = false;
    @track isByIdRunning             = false;
    @track showByIdConfirmPanel      = false;
    @track byIdConfirmSummaryLines   = [];
    @track byIdAuditLogs             = [];
    @track byIdErrorMessage          = '';

    @track byIdSampleObjectOptions = [];
    @track byIdSampleObject        = '';
    @track byIdSampleRows          = [];
    @track byIdSampleSummary       = null;
    @track byIdSampleWarnings      = [];
    @track isLoadingByIdSample     = false;

    connectedCallback() {
        this.loadBrands();
        this.loadObjects();
        this.loadRecordTypes([]);
        this.loadAuditLogs();
        this.loadByIdAuditLogs();
        this.loadDirectObjects();
    }

    disconnectedCallback() {
        Object.keys(this._timers).forEach(name => this.stopPoll(name));
    }

    loadBrands() {
        getBrands()
            .then(options => { this.brandOptions = options; })
            .catch(err => this.showError('Failed to load brands', err));
    }

    loadObjects() {
        getObjects()
            .then(options => { this.objectOptions = options; })
            .catch(err => this.showError('Failed to load objects', err));
    }

    loadRecordTypes(selectedObjects) {
        getRecordTypes({ selectedObjects: selectedObjects || [] })
            .then(options => {
                this.recordTypeOptions = options;
                const available = new Set(options.map(o => o.value));
                this.selectedRecordTypes = this.selectedRecordTypes.filter(rt => available.has(rt));
            })
            .catch(err => this.showError('Failed to load record types', err));
    }

    loadFieldConfigs() {
        this.rememberChoices();
        this.isLoading = true;
        getFieldConfigs({ selectedObjects: this.selectedObjects.length > 0 ? this.selectedObjects : null })
            .then(configs => {
                this.fieldConfigs = configs.map(cfg => mapFieldConfig(cfg, this._untickedKeys, this._historyOffKeys));
                this.isLoading = false;
            })
            .catch(err => { this.showError('Failed to load field configs', err); this.isLoading = false; });
    }

    loadPreview() {
        const run = ++this._previewRun;
        const objects = this.selectedObjects.length > 0
            ? [...this.selectedObjects]
            : this.objectOptions.map(o => o.value);
        const excludedFields = [...this._untickedKeys];
        const results = [];
        let pending = objects.length;

        this.previewByObject     = [];
        this.brandScopeNotes     = [];
        this.sampleRows          = [];
        this.sampleSummary       = null;
        this.sampleWarnings      = [];
        this.previewNote =this.selectedObjects.length > 0
            ? null
            : 'No object selected — all configured objects will be included.';
        this.isLoadingPreview = pending > 0;

        objects.forEach((objectApiName, index) => {
            setTimeout(() => {
                if (run !== this._previewRun) return;
                getPreviewCounts({
                    selectedBrands:      this.selectedBrands,
                    selectedObjects:     [objectApiName],
                    selectedRecordTypes: this.selectedRecordTypes.length > 0 ? this.selectedRecordTypes : null,
                    excludedFields:      excludedFields.length > 0 ? excludedFields : null
                })
                .then(counts => counts, err => {
                    this.errorMessage = extractErrorMessage(err);
                    return [{ objectApiName, count: -1, isContentDocOnly: false }];
                })
                .then(counts => {
                    if (run !== this._previewRun) return;
                    results.push(...counts);
                    pending--;
                    this.showPreviewResults(results, objects, pending === 0);
                });
            }, index * PREVIEW_CALL_SPACING_MS);
        });
    }

    showPreviewResults(results, objectOrder, done) {
        const ordered = [...results].sort(
            (a, b) => objectOrder.indexOf(a.objectApiName) - objectOrder.indexOf(b.objectApiName)
        );
        this.previewByObject = ordered.map(({ objectApiName, count, isContentDocOnly }) => ({
            objectApiName,
            isContentDocOnly,
            countLabel: count === -1
                ? 'Could not count'
                : isContentDocOnly
                    ? `${count} record(s) (ContentDocumentLinks to delete)`
                    : `${count} record(s)`
        }));
        const objectsFilteredBy = kind => ordered.filter(r => r.brandFilter === kind).map(r => r.objectApiName);
        const byCountry  = objectsFilteredBy('COUNTRY');
        const unfiltered = objectsFilteredBy('NONE');
        this.brandScopeNotes = [
            byCountry.length > 0 && {
                key: 'country',
                text: `Filtered by country, not by brand: ${byCountry.join(', ')}. These objects have no brand `
                    + 'field: their records are selected by the country of the selected brands.'
            },
            unfiltered.length > 0 && {
                key: 'none',
                text: `Brand filter not applicable on: ${unfiltered.join(', ')}. These objects have neither a `
                    + 'brand nor a country field, so every record will be processed. The counts below already reflect that.'
            }
        ].filter(Boolean);
        this.sampleObjectOptions = ordered
            .filter(r => !r.isContentDocOnly && r.count > 0)
            .map(r => ({ label: r.objectApiName, value: r.objectApiName }));
        if (done) {
            this.resetSample();
            this.isLoadingPreview = false;
        }
    }

    loadAuditLogs() {
        return getAuditLogs()
            .then(logs => { this.auditLogs = logs.map(mapAuditLog); })
            .catch(() => {});
    }

    handleBrandChange(event) {
        this.selectedBrands = event.detail.value;
        this.brandScopeNotes = [];
    }
    rememberChoices() {
        rememberChoices(this.fieldConfigs, this._untickedKeys, this._historyOffKeys);
    }

    rememberByIdChoices() {
        rememberChoices(this.byIdFieldConfigs, this._byIdUntickedKeys, this._byIdHistoryOffKeys);
    }

    handleObjectChange(event) {
        this.rememberChoices();
        this.selectedObjects = event.detail.value;
        this.fieldConfigs    = [];
        this.previewByObject = [];
        this.previewNote     = null;
        this.brandScopeNotes = [];
        this.loadRecordTypes(this.selectedObjects);
    }
    handleRecordTypeChange(event) {
        this.rememberChoices();
        this.selectedRecordTypes = event.detail.value;
        this.fieldConfigs        = [];
        this.previewByObject     = [];
        this.brandScopeNotes     = [];
    }
    handleSelectAllBrands() {
        this.selectedBrands = this.brandOptions.map(o => o.value);
        this.brandScopeNotes = [];
    }
    handleSelectAllObjects()      { this.selectedObjects = this.objectOptions.map(o => o.value); this.loadRecordTypes(this.selectedObjects); }
    handleSelectAllRecordTypes()  { this.selectedRecordTypes = this.recordTypeOptions.map(o => o.value); }
    handlePreview()               { this.loadFieldConfigs(); this.loadPreview(); }
    handleCheckConfig() {
        this.isCheckingConfig = true;
        getConfigHealth()
            .then(findings => {
                this.configFindings   = (findings || []).map((text, index) => ({ key: index, text }));
                this.configChecked    = true;
                this.isCheckingConfig = false;
            }, err => {
                this.showError('Configuration check failed', err);
                this.isCheckingConfig = false;
            });
    }

    resetSample() {
        const available = new Set(this.sampleObjectOptions.map(o => o.value));
        if (!available.has(this.sampleObject)) {
            this.sampleObject = this.sampleObjectOptions.length === 1
                ? this.sampleObjectOptions[0].value
                : '';
        }
        this.sampleRows     = [];
        this.sampleSummary  = null;
        this.sampleWarnings = [];
    }

    handleSampleObjectChange(event) {
        this.sampleObject   = event.detail.value;
        this.sampleRows     = [];
        this.sampleSummary  = null;
        this.sampleWarnings = [];
    }

    handleShowSample() {
        if (!this.sampleObject) return;
        this.isLoadingSample = true;
        this.sampleRows      = [];
        this.sampleSummary   = null;
        this.sampleWarnings  = [];

        this.rememberChoices();
        const excludedFields = [...this._untickedKeys];

        previewSample({
            objectApiName:       this.sampleObject,
            selectedBrands:      this.selectedBrands,
            selectedRecordTypes: this.selectedRecordTypes.length > 0 ? this.selectedRecordTypes : null,
            excludedFields:      excludedFields.length > 0 ? excludedFields : null,
            sampleSize:          SAMPLE_SIZE
        })
        .then(result => {
            const mapped        = mapSampleResult(result);
            this.sampleRows     = mapped.rows;
            this.sampleSummary  = mapped.summary;
            this.sampleWarnings = mapped.warnings;
            this.isLoadingSample = false;
        }, err => {
            this.errorMessage    = extractErrorMessage(err);
            this.isLoadingSample = false;
        });
    }
    handleFieldFilterChange(event)   { this.fieldFilterText = event.target.value; }
    handleFieldFilterRtChange(event) { this.fieldFilterRT   = event.detail.value; }
    handleSelectAllRun()       { this.fieldConfigs = setOnVisible(this.fieldConfigs, this.fieldConfigsFiltered, { enabled: true }); }
    handleDeselectAllRun()     { this.fieldConfigs = setOnVisible(this.fieldConfigs, this.fieldConfigsFiltered, { enabled: false }); }
    handleSelectAllHistory()   { this.fieldConfigs = setOnVisible(this.fieldConfigs, this.fieldConfigsFiltered, { deleteHistory: true }, true); }
    handleDeselectAllHistory() { this.fieldConfigs = setOnVisible(this.fieldConfigs, this.fieldConfigsFiltered, { deleteHistory: false }); }
    handleRefreshLogs()           { this.loadAuditLogs(); }

    handleRestoreBypass() {
        recoverAbandonedRuns()
            .then(count => {
                this.showToast(
                    count > 0 ? 'Bypass restored' : 'Nothing to restore',
                    count > 0
                        ? `${count} stopped run(s) closed and their automation bypass restored.`
                        : 'The runs shown as Running are still in progress.',
                    count > 0 ? 'success' : 'info'
                );
                this.loadAuditLogs();
                this.loadByIdAuditLogs();
            })
            .catch(err => this.showError('Restore bypass failed', err));
    }

    handleFieldToggle(event) {
        this.fieldConfigs = setOne(this.fieldConfigs, event.target.dataset.key, { enabled: event.target.checked });
    }

    handleDeleteHistoryToggle(event) {
        this.fieldConfigs = setOne(this.fieldConfigs, event.target.dataset.key, { deleteHistory: event.target.checked });
    }

    handleStart() {
        if (!this.hasPermission) {
            this.showToast('Permission Denied', 'You need the "TEKCO Anonymize Data" custom permission.', 'error');
            return;
        }
        this.rememberChoices();
        this._pendingExcludedFields        = [...this._untickedKeys];
        this._pendingDisabledHistoryFields = [...this._historyOffKeys];
        this.confirmSummaryLines = [
            { key: 'brands',      label: 'Brands',           value: this.selectedBrands.length ? this.selectedBrands.join(', ') : 'ALL' },
            { key: 'objects',     label: 'Objects',          value: this.selectedObjects.length ? this.selectedObjects.join(', ') : 'All configured objects' },
            { key: 'recordTypes', label: 'Record Types',     value: this.selectedRecordTypes.length ? this.selectedRecordTypes.join(', ') : 'All' },
            { key: 'excluded',    label: 'Excluded Fields',  value: this._pendingExcludedFields.length ? this._pendingExcludedFields.join(', ') : 'none' },
            { key: 'history',     label: 'History Disabled', value: this._pendingDisabledHistoryFields.length ? this._pendingDisabledHistoryFields.join(', ') : 'none' }
        ];
        this.showConfirmPanel = true;
    }

    handleCancelLaunch()  { this.showConfirmPanel = false; }

    handleConfirmLaunch() {
        this.showConfirmPanel = false;
        this.isRunning        = true;
        this.errorMessage     = '';
        startAnonymization({
            selectedBrands:        this.selectedBrands,
            selectedObjects:       this.selectedObjects.length > 0 ? this.selectedObjects : null,
            excludedFields:        this._pendingExcludedFields.length > 0 ? this._pendingExcludedFields : null,
            selectedRecordTypes:   this.selectedRecordTypes.length > 0 ? this.selectedRecordTypes : null,
            disabledHistoryFields: this._pendingDisabledHistoryFields.length > 0 ? this._pendingDisabledHistoryFields : null
        })
        .then(
            auditLogId => {
                this.isRunning = false;
                this.startPoll('criteria', () => this.loadAuditLogs(), () => this.auditLogs);
                this.showToast('Anonymization Started', `Audit log: ${auditLogId}`, 'success');
            },
            err => {
                this.isRunning    = false;
                this.errorMessage = extractErrorMessage(err);
                this.showToast('Error', this.errorMessage, 'error');
            }
        );
    }

    startPoll(name, load, logs) {
        this.stopPoll(name);
        this._timers[name] = setInterval(() => {
            load().then(() => {
                if (!logs().some(log => log.TEKCO_Status__c === 'Running')) this.stopPoll(name);
            });
        }, AUDIT_POLL_INTERVAL_MS);
    }

    stopPoll(name) {
        if (this._timers[name]) { clearInterval(this._timers[name]); delete this._timers[name]; }
    }

    handleByIdResolveModeChange(event) {
        this.byIdResolveMode           = event.detail.value;
        this.byIdTargetObject          = '';
        this.byIdExternalIdField       = '';
        this.byIdExternalIdFieldOptions = [];
        this.byIdResolveResult         = null;
        this.byIdFieldConfigs          = [];
        this.byIdErrorMessage          = '';
    }

    handleByIdTargetObjectChange(event) {
        this.byIdTargetObject          = event.detail.value;
        this.byIdExternalIdField       = '';
        this.byIdExternalIdFieldOptions = [];
        this.byIdResolveResult         = null;
        this.byIdFieldConfigs          = [];
        this._loadExternalIdFields();
    }

    handleByIdExternalIdFieldChange(event) {
        this.byIdExternalIdField = event.detail.value;
    }

    _loadExternalIdFields() {
        if (!this.byIdTargetObject) return;
        getExternalIdFieldsForObject({ objectApiName: this.byIdTargetObject })
            .then(fields => {
                this.byIdExternalIdFieldOptions = fields.map(f => ({ label: f, value: f }));
            })
            .catch(() => { this.byIdExternalIdFieldOptions = []; });
    }

    handleByIdInputChange(event) {
        this.byIdRawInput      = event.target.value;
        this.byIdResolveResult = null;
        this.rememberByIdChoices();
        this.byIdFieldConfigs  = [];
        this.byIdErrorMessage  = '';
    }

    handleByIdResolve() {
        const ids = this._parseByIdInput();
        if (!ids.length) return;
        this.isByIdResolving   = true;
        this.byIdResolveResult = null;
        this.rememberByIdChoices();
        this.byIdFieldConfigs  = [];
        this.byIdErrorMessage  = '';
        resolveIds({
            rawIds:          ids,
            resolveMode:     this.byIdResolveMode,
            targetObject:    this.byIdTargetObject || null,
            externalIdField: this.byIdExternalIdField || null
        })
            .then(result => {
                this.byIdResolveResult = result;
                this.isByIdResolving   = false;
                this._refreshByIdSampleOptions(result);
                if (result.totalValid > 0) this._loadByIdFieldConfigs(result);
            })
            .catch(err => {
                this.byIdErrorMessage = extractErrorMessage(err);
                this.isByIdResolving  = false;
            });
    }

    _loadByIdFieldConfigs(resolveResult) {
        const objects = [
            ...(resolveResult.directObjects || []),
            ...(resolveResult.childObjects  || [])
        ].map(o => o.objectApiName);

        if (!objects.length) return;

        getFieldConfigs({ selectedObjects: objects })
            .then(configs => {
                this.byIdFieldConfigs = configs.map(cfg => mapFieldConfig(cfg, this._byIdUntickedKeys, this._byIdHistoryOffKeys));
            })
            .catch(() => { this.byIdFieldConfigs = []; });
    }

    _refreshByIdSampleOptions(resolveResult) {
        this.byIdSampleObjectOptions = [
            ...(resolveResult.directObjects || []),
            ...(resolveResult.childObjects  || [])
        ].map(o => ({ label: o.objectApiName, value: o.objectApiName }));

        const available = new Set(this.byIdSampleObjectOptions.map(o => o.value));
        if (!available.has(this.byIdSampleObject)) {
            this.byIdSampleObject = this.byIdSampleObjectOptions.length === 1
                ? this.byIdSampleObjectOptions[0].value
                : '';
        }
        this.byIdSampleRows     = [];
        this.byIdSampleSummary  = null;
        this.byIdSampleWarnings = [];
    }

    handleByIdSampleObjectChange(event) {
        this.byIdSampleObject   = event.detail.value;
        this.byIdSampleRows     = [];
        this.byIdSampleSummary  = null;
        this.byIdSampleWarnings = [];
    }

    handleShowByIdSample() {
        if (!this.byIdSampleObject) return;
        const ids = this._parseByIdInput();
        if (!ids.length) return;

        this.isLoadingByIdSample = true;
        this.byIdSampleRows      = [];
        this.byIdSampleSummary   = null;
        this.byIdSampleWarnings  = [];

        const excludedFields = this.byIdFieldConfigs
            .filter(cfg => cfg.objectApiName === this.byIdSampleObject && !cfg.enabled)
            .map(cfg => cfg.configKey);

        previewSampleByIds({
            rawIds:          ids,
            resolveMode:     this.byIdResolveMode,
            targetObject:    this.byIdTargetObject || null,
            externalIdField: this.byIdExternalIdField || null,
            objectApiName:   this.byIdSampleObject,
            excludedFields:  excludedFields.length > 0 ? excludedFields : null,
            sampleSize:      SAMPLE_SIZE
        })
        .then(result => {
            const mapped            = mapSampleResult(result);
            this.byIdSampleRows     = mapped.rows;
            this.byIdSampleSummary  = mapped.summary;
            this.byIdSampleWarnings = mapped.warnings;
            this.isLoadingByIdSample = false;
        }, err => {
            this.byIdErrorMessage    = extractErrorMessage(err);
            this.isLoadingByIdSample = false;
        });
    }

    handleByIdFieldToggle(event) {
        this.byIdFieldConfigs = setOne(this.byIdFieldConfigs, event.target.dataset.key, { enabled: event.target.checked });
    }

    handleByIdFieldFilterChange(event)   { this.byIdFieldFilterText = event.target.value; }
    handleByIdFieldFilterRtChange(event) { this.byIdFieldFilterRT   = event.detail.value; }
    handleByIdSelectAllFields()    { this.byIdFieldConfigs = setOnVisible(this.byIdFieldConfigs, this.byIdFieldConfigsFiltered, { enabled: true }); }
    handleByIdDeselectAllFields()  { this.byIdFieldConfigs = setOnVisible(this.byIdFieldConfigs, this.byIdFieldConfigsFiltered, { enabled: false }); }
    handleByIdSelectAllHistory()   { this.byIdFieldConfigs = setOnVisible(this.byIdFieldConfigs, this.byIdFieldConfigsFiltered, { deleteHistory: true }, true); }
    handleByIdDeselectAllHistory() { this.byIdFieldConfigs = setOnVisible(this.byIdFieldConfigs, this.byIdFieldConfigsFiltered, { deleteHistory: false }); }

    handleByIdDeleteHistoryToggle(event) {
        this.byIdFieldConfigs = setOne(this.byIdFieldConfigs, event.target.dataset.key, { deleteHistory: event.target.checked });
    }

    handleByIdLaunch() {
        if (!this.hasPermission) {
            this.showToast('Permission Denied', 'You need the "TEKCO Anonymize Data" custom permission.', 'error');
            return;
        }
        const result = this.byIdResolveResult;
        const directSummary = (result?.directObjects?.length)
            ? result.directObjects.map(o => `${o.objectApiName} (${o.recordCount})`).join(', ') : '—';
        const childSummary = (result?.childObjects?.length)
            ? result.childObjects.map(o => `${o.objectApiName} (${o.recordCount})`).join(', ') : '—';
        const brandSummary = (result?.brands?.length) ? result.brands.join(', ') : '—';
        const { excluded, noHistory } = exclusionsOf(this.byIdFieldConfigs);

        this.byIdConfirmSummaryLines = [
            { key: 'total',    label: 'Total valid records', value: String(result?.totalValid ?? 0) },
            { key: 'brands',   label: 'Brands (detected)',   value: brandSummary },
            { key: 'direct',   label: 'Direct objects',      value: directSummary },
            { key: 'children', label: 'Resolved children',   value: childSummary },
            { key: 'excluded', label: 'Excluded Fields',     value: excluded.length ? excluded.join(', ') : 'none' },
            { key: 'history',  label: 'History Disabled',    value: noHistory.length ? noHistory.join(', ') : 'none' }
        ];
        this.showByIdConfirmPanel = true;
    }

    handleByIdCancelLaunch() { this.showByIdConfirmPanel = false; }

    handleByIdConfirmLaunch() {
        this.showByIdConfirmPanel = false;
        this.isByIdRunning        = true;
        this.byIdErrorMessage     = '';
        const ids = this._parseByIdInput();
        const { excluded, noHistory } = exclusionsOf(this.byIdFieldConfigs);
        startAnonymizationByIds({
            rawIds:          ids,
            resolveMode:     this.byIdResolveMode,
            targetObject:    this.byIdTargetObject || null,
            externalIdField: this.byIdExternalIdField || null,
            excludedFields:  excluded.length  > 0 ? excluded  : null,
            noHistoryFields: noHistory.length > 0 ? noHistory : null
        })
            .then(
                auditLogId => {
                    this.isByIdRunning = false;
                    this.startPoll('byId', () => this.loadByIdAuditLogs(), () => this.byIdAuditLogs);
                    this.showToast('Anonymization Started', `Audit log: ${auditLogId}`, 'success');
                },
                err => {
                    this.isByIdRunning    = false;
                    this.byIdErrorMessage = extractErrorMessage(err);
                    this.showToast('Error', this.byIdErrorMessage, 'error');
                }
            );
    }

    handleByIdRefreshLogs() { this.loadByIdAuditLogs(); }

    loadDirectObjects() {
        getDirectObjects()
            .then(options => { this.byIdDirectObjectOptions = options; })
            .catch(() => {});
    }

    loadByIdAuditLogs() {
        return getAuditLogsByid()
            .then(logs => { this.byIdAuditLogs = logs.map(mapAuditLog); })
            .catch(() => {});
    }

    _parseByIdInput() {
        const raw = this.byIdRawInput || '';
        const seen = new Set();
        return raw.split(/[\n,;]+/)
            .map(s => s.trim())
            .filter(s => s.length > 0 && !seen.has(s) && seen.add(s));
    }

    get resolveModeOptions()        { return RESOLVE_MODE_OPTIONS; }
    get isExternalIdMode()          { return this.byIdResolveMode === 'EXTERNAL_ID'; }

    get byIdParsedCountLabel() {
        const count = this._parseByIdInput().length;
        const label = this.isExternalIdMode ? 'value(s) detected' : 'ID(s) detected';
        return count > 0 ? `${count} ${label}` : (this.isExternalIdMode ? 'Paste values above' : 'Paste IDs above');
    }

    get isByIdResolveDisabled() {
        if (this._parseByIdInput().length === 0 || this.isByIdResolving) return true;
        if (this.isExternalIdMode && (!this.byIdTargetObject || !this.byIdExternalIdField)) return true;
        return false;
    }

    get hasByIdResolveResult()    { return !!this.byIdResolveResult; }
    get hasByIdDirectObjects()    { return !!(this.byIdResolveResult?.directObjects?.length > 0); }
    get hasByIdChildObjects()     { return !!(this.byIdResolveResult?.childObjects?.length  > 0); }
    get hasByIdInvalidIds()       { return !!(this.byIdResolveResult?.invalidIds?.length    > 0); }
    get hasByIdAnyValid()         { return !!(this.byIdResolveResult?.totalValid > 0); }
    get byIdExternalIdFieldDisabled() { return !this.byIdTargetObject || this.byIdExternalIdFieldOptions.length === 0; }
    get hasByIdAuditLogs()        { return this.byIdAuditLogs.length > 0; }
    get hasRunningByIdLog()       { return this.byIdAuditLogs.some(log => log.TEKCO_Status__c === 'Running'); }

    get hasByIdSampleObjects()    { return this.byIdSampleObjectOptions.length > 0; }
    get hasByIdSampleRows()        { return this.byIdSampleRows.length > 0; }
    get hasByIdSampleWarnings()    { return this.byIdSampleWarnings.length > 0; }
    get isByIdSampleDisabled()     { return !this.byIdSampleObject || this.isLoadingByIdSample; }
    get hasByIdFieldConfigs()     { return this.byIdFieldConfigs.length > 0; }
    get isByIdLaunchDisabled()    { return !this.hasPermission || !this.hasByIdAnyValid || this.isByIdRunning; }
    get byIdLaunchLabel()         { return this.isByIdRunning ? 'Running...' : 'Launch Anonymization'; }

    get byIdFieldConfigsFiltered() {
        return filterFieldConfigs(this.byIdFieldConfigs, this.byIdFieldFilterText, this.byIdFieldFilterRT, null);
    }

    get byIdFieldFilterRtOptions() { return recordTypeFilterOptions(this.byIdFieldConfigs); }
    get byIdFieldConfigsByObject() { return groupByObject(this.byIdFieldConfigsFiltered); }

    get hasFieldConfigs()      { return this.fieldConfigs.length > 0; }
    get hasConfigFindings()    { return this.configFindings.length > 0; }
    get configIsClean()        { return this.configChecked && this.configFindings.length === 0; }
    get hasPreview()           { return this.previewByObject.length > 0; }
    get hasSampleObjects()     { return this.sampleObjectOptions.length > 0; }
    get hasSampleRows()        { return this.sampleRows.length > 0; }
    get hasSampleWarnings()    { return this.sampleWarnings.length > 0; }
    get isSampleDisabled()     { return !this.sampleObject || this.isLoadingSample; }
    get hasAuditLogs()         { return this.auditLogs.length > 0; }
    get hasRunningLog()        { return this.auditLogs.some(log => log.TEKCO_Status__c === 'Running'); }
    get hasRecordTypeOptions() { return this.recordTypeOptions.length > 0; }
    get isStartDisabled()      { return !this.hasPermission || this.isRunning; }
    get startLabel()           { return this.isRunning ? 'Running...' : 'Launch Anonymization'; }
    get permissionWarning() {
        return this.hasPermission ? ''
            : 'You need the "TEKCO Anonymize Data" custom permission to trigger anonymization.';
    }

    get fieldConfigsFiltered() {
        return filterFieldConfigs(this.fieldConfigs, this.fieldFilterText, this.fieldFilterRT, this.selectedRecordTypes);
    }

    get fieldFilterRtOptions() { return recordTypeFilterOptions(this.fieldConfigs); }
    get fieldConfigsByObject() { return groupByObject(this.fieldConfigsFiltered); }

    showError(context, err) {
        console.error(`[TekcoAnonymizationAdmin] ${context}:`, extractErrorMessage(err));
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}