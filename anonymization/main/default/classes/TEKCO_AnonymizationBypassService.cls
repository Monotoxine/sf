/**
 * @description Raises every boolean bypass flag for the running user during a run, then restores them.
 *              The setting comes from TEKCO_AnonymizationOrgConfig__mdt; blank means no bypass.
 */
public inherited sharing class TEKCO_AnonymizationBypassService {

    private static String bypassObject() {
        return TEKCO_AnonymizationOrgConfigService.getConfig().bypassObjectApiName;
    }

    public class BypassSnapshot {
        public Id                   userId;
        public Boolean              hasPreExistingRecord;
        public Map<String, Boolean> preExistingFieldValues;
    }

    public static String serialize(BypassSnapshot snapshot) {
        return JSON.serialize(snapshot);
    }

    public static BypassSnapshot deserialize(String serialized) {
        if (String.isBlank(serialized)) return null;
        return (BypassSnapshot) JSON.deserialize(serialized, BypassSnapshot.class);
    }

    private static List<String> bypassFieldNames;

    private static Boolean bypassAvailable() {
        return String.isNotBlank(bypassObject())
            && TEKCO_AnonymizationOrgConfigService.hasObject(bypassObject());
    }

    private static List<String> getBypassFieldNames() {
        if (bypassFieldNames != null) return bypassFieldNames;
        bypassFieldNames = new List<String>();
        Map<String, Schema.SObjectField> fieldMap =
            TEKCO_AnonymizationOrgConfigService.getFieldMap(bypassObject());
        if (fieldMap == null) return bypassFieldNames;
        for (String fieldName : fieldMap.keySet()) {
            Schema.DescribeFieldResult fd = fieldMap.get(fieldName).getDescribe();
            if (fd.getType() == Schema.DisplayType.BOOLEAN && fd.isUpdateable()) {
                bypassFieldNames.add(fieldName);
            }
        }
        return bypassFieldNames;
    }

    private static SObject getOrNewBypassRecord(Id userId) {
        List<String> fieldNames = getBypassFieldNames();
        String selectList = fieldNames.isEmpty() ? 'Id' : 'Id, ' + String.join(fieldNames, ', ');
        List<SObject> existing = Database.queryWithBinds(
            'SELECT ' + selectList + ' FROM ' + bypassObject()
                + ' WHERE SetupOwnerId = :userId LIMIT 1',
            new Map<String, Object>{ 'userId' => userId },
            AccessLevel.SYSTEM_MODE
        );
        if (!existing.isEmpty()) return existing[0];

        SObject bypassRecord =
            TEKCO_AnonymizationOrgConfigService.getSObjectType(bypassObject()).newSObject();
        bypassRecord.put('SetupOwnerId', userId);
        return bypassRecord;
    }

    private static void saveBypassRecord(SObject bypassRecord) {
        if (bypassRecord.Id == null) {
            Database.insert(bypassRecord);
        } else {
            Database.update(bypassRecord);
        }
    }

    public static void lockOrgWideRow() {
        if (!bypassAvailable()) return;
        List<SObject> orgDefault = Database.queryWithBinds(
            'SELECT Id FROM ' + bypassObject() + ' WHERE SetupOwnerId = :orgId LIMIT 1 FOR UPDATE',
            new Map<String, Object>{ 'orgId' => UserInfo.getOrganizationId() },
            AccessLevel.SYSTEM_MODE
        );
        if (orgDefault.isEmpty()) {
            System.debug(LoggingLevel.WARN, 'No org-wide ' + bypassObject()
                + ' row to lock; same-time schedules are not serialized.');
        }
    }

    public static BypassSnapshot activate() {
        BypassSnapshot snapshot = new BypassSnapshot();
        snapshot.userId = UserInfo.getUserId();
        snapshot.preExistingFieldValues = new Map<String, Boolean>();
        snapshot.hasPreExistingRecord = false;

        if (!bypassAvailable()) return snapshot;

        SObject bypassRecord = getOrNewBypassRecord(UserInfo.getUserId());
        snapshot.hasPreExistingRecord = (bypassRecord.Id != null);

        for (String fieldName : getBypassFieldNames()) {
            if (snapshot.hasPreExistingRecord) {
                snapshot.preExistingFieldValues.put(
                    fieldName,
                    bypassRecord.get(fieldName) == true
                );
            }
            bypassRecord.put(fieldName, true);
        }

        saveBypassRecord(bypassRecord);
        return snapshot;
    }

    public static void restoreQuietly(BypassSnapshot snapshot) {
        try {
            restore(snapshot);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Bypass restore failed; flags may remain enabled: ' + e.getMessage());
        }
    }

    public static void restore(BypassSnapshot snapshot) {
        if (snapshot == null) return;
        if (!bypassAvailable()) return;

        SObject recordToRestore = getOrNewBypassRecord(
            snapshot.userId != null ? snapshot.userId : UserInfo.getUserId()
        );

        if (!snapshot.hasPreExistingRecord) {
            for (String fieldName : getBypassFieldNames()) {
                recordToRestore.put(fieldName, false);
            }
        } else {
            for (String fieldName : snapshot.preExistingFieldValues.keySet()) {
                recordToRestore.put(fieldName, snapshot.preExistingFieldValues.get(fieldName));
            }
        }

        saveBypassRecord(recordToRestore);
    }
}