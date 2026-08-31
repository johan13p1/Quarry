import Foundation

// MARK: - Ein gekoppelter Rechner

/// Ein Quarry Outpost, mit dem dieser Mac schon gekoppelt ist.
///
/// Hier steht nur, wo er zu finden ist und wie er heißt. Der Schlüssel liegt
/// in der Keychain, nicht in dieser Datei — wie bei jedem Modellschlüssel
/// auch.
struct StoredOutpost: Identifiable, Codable, Hashable, Sendable {
    /// Die Kennung, die der Outpost selbst vergeben hat.
    var id: String
    var name: String
    /// Zuletzt bekannte Adresse, samt Port: „http://192.168.178.20:11435“.
    /// Sie kann veralten — dann findet die Suche den Rechner unter seiner
    /// Kennung wieder und trägt die neue ein.
    var host: String

    /// Wo sein Schlüssel liegt.
    var keychainAccount: String { "outpost-\(id)" }
}

// MARK: - Koppeln und benutzen

extension AppState {

    /// Der Schlüssel eines gekoppelten Outposts.
    func outpostToken(_ outpost: StoredOutpost) -> String? {
        Keychain.get(account: outpost.keychainAccount)
    }

    func storedOutpost(id: String) -> StoredOutpost? {
        outposts.first { $0.id == id }
    }

    /// Koppelt mit einem gefundenen Rechner.
    ///
    /// Der kurze Code wird einmal gegen den langen Schlüssel getauscht;
    /// danach wird er nicht mehr gebraucht, und drüben darf er sich ändern,
    /// ohne dass hier etwas kaputtgeht.
    @discardableResult
    func pairOutpost(_ found: FoundOutpost, code: String) async -> Bool {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastError = "Type the code shown on that machine."
            return false
        }
        guard !found.host.isEmpty, let url = URL(string: found.baseHost + "/outpost/pair") else {
            lastError = "That outpost has not given out its address yet. Try again in a moment."
            return false
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? JSONEncoder().encode(["code": trimmed])
        // Im Heimnetz ist die Gegenstelle sofort da oder gar nicht.
        request.timeoutInterval = 10

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let payload = try? JSONValue.from(jsonData: data)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                // Der Outpost sagt selbst, was los ist — falscher Code oder
                // zu viele Versuche. Das ist besser als jede Vermutung hier.
                lastError = payload?["error"]?.stringValue
                    ?? "That machine refused the code (\(http.statusCode))."
                return false
            }
            guard let token = payload?["token"]?.stringValue, !token.isEmpty else {
                lastError = "That machine answered without a key."
                return false
            }

            let outpost = StoredOutpost(
                id: payload?["id"]?.stringValue ?? found.id,
                name: payload?["name"]?.stringValue ?? found.name,
                host: found.baseHost)

            if let failure = Keychain.set(token, account: outpost.keychainAccount) {
                lastError = "Could not store the key: \(failure)"
                return false
            }
            remember(outpost)
            selectOutpost(outpost)
            return true
        } catch {
            lastError = "Could not reach that machine: \(error.localizedDescription)"
            return false
        }
    }

    /// Nimmt einen gekoppelten Rechner in die Liste auf oder frischt ihn auf.
    func remember(_ outpost: StoredOutpost) {
        if let index = outposts.firstIndex(where: { $0.id == outpost.id }) {
            outposts[index] = outpost
        } else {
            outposts.append(outpost)
        }
        persistSettings()
    }

    /// Zeigt den Ollama-Bereich auf diesen Outpost.
    ///
    /// Gibt `false` zurück, wenn der Schlüssel nicht mehr da ist — dann muss
    /// neu gekoppelt werden, und das soll dastehen statt einer leeren Liste.
    @discardableResult
    func selectOutpost(_ outpost: StoredOutpost) -> Bool {
        guard let token = outpostToken(outpost) else {
            lastError = "The key for “\(outpost.name)” is gone. Pair with it again."
            return false
        }
        let destination = outpost.host.trimmingTrailingSlash + "/v1"
        if ollama.outpostID != outpost.id || ollama.apiBaseURL != destination {
            removeOutpostModels()
        }
        ollama.use(
            host: outpost.host, token: token,
            outpostID: outpost.id, outpostName: outpost.name)
        selectedOutpostID = outpost.id
        persistSettings()
        Task { await refreshOllamaSource() }
        return true
    }

    /// Zurück zum Ollama auf diesem Mac.
    func selectThisMac() {
        ollama.useThisMac()
        selectedOutpostID = nil
        removeOutpostModels()
        persistSettings()
        Task { await refreshOllamaSource() }
    }

    /// Trennt die Kopplung. Die Modelle dieses Rechners sind flüchtig und
    /// verschwinden mit ihrer Verbindung aus Quarrys Modellliste.
    func forgetOutpost(_ outpost: StoredOutpost) {
        _ = Keychain.delete(account: outpost.keychainAccount)
        outposts.removeAll { $0.id == outpost.id }
        if selectedOutpostID == outpost.id { selectThisMac() }
        persistSettings()
    }

    /// Trägt eine neue Adresse nach, wenn die Suche den Rechner unter seiner
    /// Kennung woanders wiederfindet.
    ///
    /// Genau dafür ist die Kennung da: Ein Router, der über Nacht neu
    /// verteilt, soll keine Kopplung kosten.
    func reconcile(_ found: FoundOutpost) {
        guard !found.host.isEmpty,
              let index = outposts.firstIndex(where: { $0.id == found.id }),
              outposts[index].host != found.baseHost || outposts[index].name != found.name
        else { return }

        outposts[index].host = found.baseHost
        outposts[index].name = found.name
        persistSettings()
        // Zeigt der Bereich gerade dorthin, muss er mitwandern — sonst
        // klopfte er weiter an die alte Adresse.
        if selectedOutpostID == found.id { selectOutpost(outposts[index]) }
    }
}
