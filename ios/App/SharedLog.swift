import Foundation
import CloudKit
import Observation
import UIKit
import SwiftUI

/// Geteiltes Protokoll über iCloud (4.25) — z. B. beide Eltern eines Kindes.
///
/// Prinzip (Andrés Entscheidungen 09.12.):
/// - Geteilt werden NUR Einträge. Grundplan, Erinnerungen, Bestand, Module
///   bleiben je Gerät eigen.
/// - Jedes Gerät stellt seine Erinnerung selbst ein; trägt jemand ein,
///   rückt der Timer auf allen Geräten nach (DataStore.applyShared).
/// - Alle Teilnehmenden dürfen eintragen und ändern (Lesen + Schreiben).
///
/// Technik: Eigene Zone `BDMProtokoll` in der PRIVATEN Datenbank des
/// Besitzers, zonenweite CKShare. Teilnehmende sehen die Zone in ihrer
/// GETEILTEN Datenbank. Abgleich über CKSyncEngine (iOS 17), ein Datensatz
/// je Eintrag (recordName = Eintrags-UUID, Feld `payload` = JSON des
/// ToiletEntry — neue Felder reisen so ohne Schema-Änderung mit).
/// Konflikte: der zuletzt Schreibende gewinnt.
///
/// Daten liegen ausschließlich in den iCloud-Konten der Beteiligten.
@Observable
final class SharedLog: NSObject, CKSyncEngineDelegate, @unchecked Sendable {

    static let shared = SharedLog()

    static let containerID = "iCloud.blase-und-darm.Blase-und-Darm"
    static let zoneName = "BDMProtokoll"
    static let recordType = "Entry"

    enum Role: String, Codable { case off, owner, participant }

    struct ShareState: Codable, Equatable {
        var role: Role = .off
        var zoneName: String = SharedLog.zoneName
        var ownerName: String = CKCurrentUserDefaultName
    }

    // MARK: - Beobachtbarer Zustand (UI)

    private(set) var state: ShareState
    private(set) var lastSync: Date?
    private(set) var busy = false
    /// Fehlermeldung für die Einstellungen.
    var errorText: String?
    /// Einmal-Hinweis (Alert), z. B. nach dem Annehmen einer Einladung.
    var notice: String?

    var isActive: Bool { state.role != .off }

    // MARK: - Intern

    @ObservationIgnored private weak var store: DataStore?
    @ObservationIgnored private var engine: CKSyncEngine?
    /// Berechnet statt gespeichert: Vorschauen ohne iCloud-Berechtigung stürzen sonst ab.
    private var container: CKContainer { CKContainer(identifier: SharedLog.containerID) }
    /// Server-Fassung nach einem Konflikt — wird beim nächsten Senden befüllt.
    @ObservationIgnored private var serverRecords: [String: CKRecord] = [:]
    @ObservationIgnored private var sharingDelegate: SharingDelegate?

    private static let stateKey = "bb_share_state"
    private static let engineStateKey = "bb_share_engine_state"
    private static let lastSyncKey = "bb_share_last_sync"

    private override init() {
        if let data = UserDefaults.standard.data(forKey: Self.stateKey),
           let s = try? JSONDecoder().decode(ShareState.self, from: data) {
            state = s
        } else {
            state = .init()
        }
        lastSync = UserDefaults.standard.object(forKey: Self.lastSyncKey) as? Date
        super.init()
    }

    /// Einmal beim App-Start: Store verbinden und — falls aktiv — die Engine starten.
    func attach(_ store: DataStore) {
        self.store = store
        if isActive { makeEngine() }
    }

    var zoneID: CKRecordZone.ID {
        CKRecordZone.ID(zoneName: state.zoneName, ownerName: state.ownerName)
    }

    private func setState(_ new: ShareState) {
        state = new
        if let data = try? JSONEncoder().encode(new) {
            UserDefaults.standard.set(data, forKey: Self.stateKey)
        }
    }

    private func markSynced() {
        let now = Date.now
        DispatchQueue.main.async {
            self.lastSync = now
            self.errorText = nil
        }
        UserDefaults.standard.set(now, forKey: Self.lastSyncKey)
    }

    private func showError(_ error: Error) {
        let text = (error as? CKError).map(Self.message(for:)) ?? error.localizedDescription
        DispatchQueue.main.async { self.errorText = text }
    }

    static func message(for error: CKError) -> String {
        switch error.code {
        case .notAuthenticated:
            return String(localized: "Bitte auf diesem iPhone bei iCloud anmelden.")
        case .networkUnavailable, .networkFailure:
            return String(localized: "Keine Verbindung — der Abgleich läuft weiter, sobald das iPhone wieder online ist.")
        case .quotaExceeded:
            return String(localized: "Der iCloud-Speicher ist voll.")
        default:
            return error.localizedDescription
        }
    }

    // MARK: - Engine

    private func makeEngine() {
        guard isActive else { engine = nil; return }
        let db = state.role == .owner ? container.privateCloudDatabase : container.sharedCloudDatabase
        var serialization: CKSyncEngine.State.Serialization?
        if let data = UserDefaults.standard.data(forKey: Self.engineStateKey) {
            serialization = try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
        }
        var config = CKSyncEngine.Configuration(database: db, stateSerialization: serialization, delegate: self)
        config.automaticallySync = true
        engine = CKSyncEngine(config)
    }

    private func resetEngine() {
        engine = nil
        serverRecords = [:]
        UserDefaults.standard.removeObject(forKey: Self.engineStateKey)
    }

    /// Beim Öffnen der App: sicherheitshalber holen und senden
    /// (Push kann ausbleiben, z. B. im Stromsparmodus).
    func syncNow() {
        guard let engine else { return }
        Task {
            do {
                try await engine.fetchChanges()
                try await engine.sendChanges()
            } catch {
                showError(error)
            }
        }
    }

    // MARK: - Lokale Änderungen melden (aus DataStore)

    func entriesSaved(_ ids: [UUID]) {
        guard let engine, !ids.isEmpty else { return }
        let zone = zoneID
        engine.state.add(pendingRecordZoneChanges: ids.map {
            .saveRecord(CKRecord.ID(recordName: $0.uuidString, zoneID: zone))
        })
    }

    func entriesDeleted(_ ids: [UUID]) {
        guard let engine, !ids.isEmpty else { return }
        let zone = zoneID
        engine.state.add(pendingRecordZoneChanges: ids.map {
            .deleteRecord(CKRecord.ID(recordName: $0.uuidString, zoneID: zone))
        })
    }

    // MARK: - Datensatz <-> Eintrag (rein, testbar)

    static func payload(for entry: ToiletEntry) -> Data? {
        try? JSONEncoder().encode(entry)
    }

    static func entry(fromPayload data: Data) -> ToiletEntry? {
        try? JSONDecoder().decode(ToiletEntry.self, from: data)
    }

    static func entry(from record: CKRecord) -> ToiletEntry? {
        guard record.recordType == recordType,
              let data = record["payload"] as? Data else { return nil }
        return entry(fromPayload: data)
    }

    static func fill(_ record: CKRecord, with entry: ToiletEntry) {
        record["payload"] = payload(for: entry) as CKRecordValue?
        record["timestamp"] = entry.timestamp as CKRecordValue
    }

    // MARK: - Besitzer: Teilen starten / verwalten / beenden

    @MainActor
    func startOrManageSharing() async {
        guard state.role != .participant else { return }
        busy = true
        defer { busy = false }
        do {
            guard try await container.accountStatus() == .available else {
                errorText = String(localized: "Bitte auf diesem iPhone bei iCloud anmelden.")
                return
            }
            let db = container.privateCloudDatabase
            let zone = CKRecordZone(zoneName: Self.zoneName)
            let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zone.zoneID)

            var share: CKShare?
            if state.role == .owner {
                share = try? await db.record(for: shareID) as? CKShare
            }
            if share == nil {
                _ = try await db.modifyRecordZones(saving: [zone], deleting: [])
                if let existing = try? await db.record(for: shareID) as? CKShare {
                    share = existing
                } else {
                    let newShare = CKShare(recordZoneID: zone.zoneID)
                    newShare[CKShare.SystemFieldKey.title] = String(localized: "Blase & Darm — gemeinsames Protokoll") as CKRecordValue
                    newShare.publicPermission = .none
                    let result = try await db.modifyRecords(saving: [newShare], deleting: [])
                    share = try result.saveResults[newShare.recordID]?.get() as? CKShare
                }
            }
            guard let share else { return }

            if state.role != .owner {
                resetEngine()
                setState(ShareState(role: .owner, zoneName: zone.zoneID.zoneName, ownerName: CKCurrentUserDefaultName))
                makeEngine()
                // Bisheriges Protokoll komplett hochladen
                entriesSaved(store?.entries.map(\.id) ?? [])
            }
            presentSharingController(for: share)
        } catch {
            showError(error)
        }
    }

    @MainActor
    func stopSharing() async {
        guard state.role == .owner else { return }
        busy = true
        defer { busy = false }
        // Zone löschen = Freigabe weg, Teilnehmende verlieren den Zugriff.
        // Die Einträge bleiben auf diesem iPhone.
        _ = try? await container.privateCloudDatabase.modifyRecordZones(saving: [], deleting: [zoneID])
        resetEngine()
        setState(.init())
    }

    // MARK: - Teilnehmende: annehmen / verlassen

    @MainActor
    func accept(_ metadata: CKShare.Metadata) async {
        if metadata.participantRole == .owner {
            notice = String(localized: "Das ist dein eigenes geteiltes Protokoll.")
            return
        }
        if state.role == .owner {
            notice = String(localized: "Du teilst auf diesem iPhone schon dein eigenes Protokoll. Beende das zuerst in den Einstellungen, dann kannst du die Einladung annehmen.")
            return
        }
        busy = true
        defer { busy = false }
        do {
            let acceptContainer = CKContainer(identifier: metadata.containerIdentifier)
            _ = try await acceptContainer.accept(metadata)
            let zone = metadata.share.recordID.zoneID
            let wasParticipant = state.role == .participant
            resetEngine()
            if !wasParticipant { store?.enterSharedLog() }
            setState(ShareState(role: .participant, zoneName: zone.zoneName, ownerName: zone.ownerName))
            makeEngine()
            try? await engine?.fetchChanges()
            notice = String(localized: "Du siehst jetzt das gemeinsame Protokoll. Dein bisheriges Protokoll auf diesem iPhone ist gesichert und kommt zurück, wenn du das Teilen verlässt. Erinnerungen stellst du hier selbst ein.")
        } catch {
            showError(error)
            notice = errorText ?? error.localizedDescription
        }
    }

    @MainActor
    func leave() async {
        guard state.role == .participant else { return }
        busy = true
        defer { busy = false }
        // Zone aus der geteilten Datenbank entfernen = Teilnahme beenden.
        _ = try? await container.sharedCloudDatabase.modifyRecordZones(saving: [], deleting: [zoneID])
        endLocally()
    }

    /// Teilen auf diesem Gerät beenden, ohne Server-Aufrufe
    /// (Zone weg, Konto gewechselt, Daten löschen).
    private func endLocally() {
        let wasParticipant = state.role == .participant
        resetEngine()
        let work = {
            self.setState(.init())
            if wasParticipant { self.store?.leaveSharedLog() }
        }
        // Synchron, wenn schon auf dem Main-Thread (z. B. vor „Alle Daten
        // löschen“ — sonst käme das alte Protokoll NACH dem Löschen zurück).
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    /// Für „Alle Daten löschen“: Teilen vorher sauber beenden.
    @MainActor
    func disconnectBeforeReset() async {
        switch state.role {
        case .owner: await stopSharing()
        case .participant: await leave()
        case .off: break
        }
    }

    // MARK: - Freigabe-Dialog (UICloudSharingController)

    @MainActor
    private func presentSharingController(for share: CKShare) {
        guard let top = Self.topViewController() else { return }
        let controller = UICloudSharingController(share: share, container: container)
        controller.availablePermissions = [.allowPrivate, .allowReadWrite]
        let delegate = SharingDelegate { [weak self] in
            Task { @MainActor in await self?.stopSharing() }
        }
        sharingDelegate = delegate
        controller.delegate = delegate
        top.present(controller, animated: true)
    }

    @MainActor
    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var vc = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
        while let presented = vc?.presentedViewController { vc = presented }
        return vc
    }

    // MARK: - CKSyncEngineDelegate

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        switch event {
        case .stateUpdate(let update):
            if let data = try? JSONEncoder().encode(update.stateSerialization) {
                UserDefaults.standard.set(data, forKey: Self.engineStateKey)
            }

        case .accountChange(let change):
            switch change.changeType {
            case .signIn:
                break
            case .signOut, .switchAccounts:
                endLocally()
            @unknown default:
                break
            }

        case .fetchedDatabaseChanges(let changes):
            // Zone gelöscht = Besitzer hat das Teilen beendet (oder wir sind raus)
            let mine = zoneID
            if changes.deletions.contains(where: { $0.zoneID == mine }) {
                endLocally()
                DispatchQueue.main.async {
                    self.notice = String(localized: "Das gemeinsame Protokoll wurde beendet.")
                }
            }

        case .fetchedRecordZoneChanges(let changes):
            let saved = changes.modifications.compactMap { Self.entry(from: $0.record) }
            let deleted = changes.deletions.compactMap { UUID(uuidString: $0.recordID.recordName) }
            if !saved.isEmpty || !deleted.isEmpty {
                await MainActor.run {
                    self.store?.applyShared(saved: saved, deleted: deleted)
                }
            }
            markSynced()

        case .sentRecordZoneChanges(let sent):
            var retry: [CKSyncEngine.PendingRecordZoneChange] = []
            var needsZone = false
            for failure in sent.failedRecordSaves {
                let id = failure.record.recordID
                switch failure.error.code {
                case .serverRecordChanged:
                    // Zuletzt Schreibender gewinnt: Server-Fassung übernehmen,
                    // unseren Inhalt hineinschreiben, erneut senden.
                    if let server = failure.error.serverRecord {
                        serverRecords[id.recordName] = server
                    }
                    retry.append(.saveRecord(id))
                case .zoneNotFound:
                    if state.role == .owner {
                        needsZone = true
                        retry.append(.saveRecord(id))
                    } else {
                        endLocally()
                    }
                case .unknownItem:
                    serverRecords[id.recordName] = nil
                    retry.append(.saveRecord(id))
                case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable,
                     .notAuthenticated, .operationCancelled, .requestRateLimited:
                    break   // Engine versucht es selbst erneut
                default:
                    showError(failure.error)
                }
            }
            for record in sent.savedRecords {
                serverRecords[record.recordID.recordName] = nil
            }
            if needsZone {
                syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
            }
            if !retry.isEmpty {
                syncEngine.state.add(pendingRecordZoneChanges: retry)
            }
            if sent.failedRecordSaves.isEmpty { markSynced() }

        default:
            break
        }
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext,
                                   syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        guard !pending.isEmpty else { return nil }
        let snapshot: [UUID: ToiletEntry] = await MainActor.run {
            Dictionary((self.store?.entries ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { recordID in
            guard let uuid = UUID(uuidString: recordID.recordName), let entry = snapshot[uuid] else {
                // Inzwischen gelöscht: nicht mehr senden
                syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
                return nil
            }
            let record = self.serverRecords[recordID.recordName]
                ?? CKRecord(recordType: Self.recordType, recordID: recordID)
            Self.fill(record, with: entry)
            return record
        }
    }
}

// MARK: - Delegate des Freigabe-Dialogs

private final class SharingDelegate: NSObject, UICloudSharingControllerDelegate {
    let onStop: () -> Void
    init(onStop: @escaping () -> Void) { self.onStop = onStop }

    func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: Error) {
        SharedLog.shared.errorText = error.localizedDescription
    }

    func itemTitle(for csc: UICloudSharingController) -> String? {
        String(localized: "Blase & Darm — gemeinsames Protokoll")
    }

    func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) {
        onStop()
    }
}

// MARK: - Einladung annehmen (Scene-Delegate)

/// Nimmt iCloud-Einladungen entgegen. SwiftUI hat dafür keinen eigenen
/// Einstieg — deshalb über den Scene-Delegate (siehe AppDelegate).
final class ShareSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        if let metadata = connectionOptions.cloudKitShareMetadata {
            Task { @MainActor in await SharedLog.shared.accept(metadata) }
        }
    }

    func windowScene(_ windowScene: UIWindowScene,
                     userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata) {
        Task { @MainActor in await SharedLog.shared.accept(cloudKitShareMetadata) }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Für den Abgleich per Push (CKSyncEngine abonniert die Zone selbst).
        application.registerForRemoteNotifications()
        return true
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = ShareSceneDelegate.self
        return config
    }
}

// MARK: - Einstellungen

struct SharedLogSection: View {
    @State private var log = SharedLog.shared
    @State private var confirmStop = false
    @State private var confirmLeave = false

    var body: some View {
        Section {
            switch log.state.role {
            case .off:
                Button {
                    Task { await log.startOrManageSharing() }
                } label: {
                    Label("Protokoll teilen …", systemImage: "person.2.fill")
                }
                .disabled(log.busy)

            case .owner:
                Label("Du teilst dein Protokoll", systemImage: "person.2.fill")
                    .foregroundStyle(.primary)
                syncLine
                Button {
                    Task { await log.startOrManageSharing() }
                } label: {
                    Label("Personen verwalten …", systemImage: "person.crop.circle.badge.plus")
                }
                .disabled(log.busy)
                Button(role: .destructive) { confirmStop = true } label: {
                    Text("Teilen beenden")
                }
                .disabled(log.busy)

            case .participant:
                Label("Du siehst ein gemeinsames Protokoll", systemImage: "person.2.fill")
                syncLine
                Button(role: .destructive) { confirmLeave = true } label: {
                    Text("Gemeinsames Protokoll verlassen")
                }
                .disabled(log.busy)
            }

            if log.busy {
                ProgressView()
            }
            if let err = log.errorText {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Mit anderen teilen")
        } footer: {
            Text(footer)
                .font(.caption)
        }
        .confirmationDialog("Teilen beenden?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Teilen beenden", role: .destructive) { Task { await log.stopSharing() } }
        } message: {
            Text("Alle Eingeladenen verlieren den Zugriff. Deine Einträge bleiben auf diesem iPhone.")
        }
        .confirmationDialog("Gemeinsames Protokoll verlassen?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Verlassen", role: .destructive) { Task { await log.leave() } }
        } message: {
            Text("Das gemeinsame Protokoll verschwindet von diesem iPhone, für die anderen bleibt es erhalten. Dein früheres eigenes Protokoll kommt zurück.")
        }
    }

    @ViewBuilder private var syncLine: some View {
        if let last = log.lastSync {
            Text("Zuletzt abgeglichen: \(last.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var footer: String {
        switch log.state.role {
        case .off:
            return String(localized: "Teile dein Protokoll über iCloud mit anderen iPhones — zum Beispiel, wenn sich beide Eltern um das Katheterisieren kümmern. Alle sehen dieselben Einträge und können eintragen. Erinnerungen stellt jedes iPhone selbst ein. Die Daten liegen nur in iCloud, nicht beim Entwickler.")
        case .owner, .participant:
            return String(localized: "Neue Einträge erscheinen auf allen beteiligten iPhones. Trägt jemand eine Entleerung ein, rückt die Erinnerung überall nach. Erinnerungen, Grundplan und Bestand bleiben je iPhone eigen.")
        }
    }
}
