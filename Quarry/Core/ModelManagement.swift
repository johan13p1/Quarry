import Foundation

extension AppState {
    /// Reordering changes only the persisted list, never the selected model or
    /// a chat's/team's references. Moving down places the item after its target.
    @discardableResult
    func moveModel(_ id: UUID, to targetID: UUID) -> Bool {
        guard let source = models.firstIndex(where: { $0.id == id }),
              let destination = models.firstIndex(where: { $0.id == targetID }),
              source != destination else { return false }
        let model = models.remove(at: source)
        models.insert(model, at: destination)
        persistModels()
        return true
    }

    /// Update in place so existing chats, agent teams and context overrides keep
    /// pointing at the same profile. A blank key means keep the stored key.
    @discardableResult
    func updateModel(
        _ id: UUID,
        modelID: String,
        displayName: String,
        apiKey: String,
        flavor: APIFlavor,
        baseURL: String,
        providerID: String?,
        storeKey: @MainActor (String, String) -> String? = { Keychain.set($0, account: $1) }
    ) -> Bool {
        guard let index = models.firstIndex(where: { $0.id == id }) else {
            lastError = "This model no longer exists."
            return false
        }
        let name = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            lastError = "The model ID must not be empty."
            return false
        }
        guard let url = URL(string: endpoint),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else {
            lastError = "Enter a valid HTTP or HTTPS endpoint."
            return false
        }

        var updated = models[index]
        let needsKey = Provider.find(providerID)?.needsKey ?? true
        guard !needsKey || !key.isEmpty || updated.canReuseKey(at: endpoint) else {
            lastError = "The endpoint changed. Enter its API key before saving."
            return false
        }
        if !key.isEmpty, let failure = storeKey(key, updated.keychainAccount) {
            lastError = "Could not store the API key: \(failure)"
            return false
        }
        updated.name = name
        updated.displayName = label.isEmpty ? nil : label
        updated.flavor = flavor
        updated.baseURL = endpoint
        updated.providerID = providerID
        models[index] = updated
        persistModels()
        return true
    }
}

extension ModelProfile {
    /// A saved credential must not silently follow an edit to another server
    /// (or a downgrade from HTTPS). Paths on the same origin share the key.
    func canReuseKey(at endpoint: String) -> Bool {
        guard let old = URLComponents(string: resolvedBaseURL),
              let new = URLComponents(string: endpoint),
              let oldHost = old.host, let newHost = new.host else { return false }
        func port(_ url: URLComponents) -> Int? {
            url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)
        }
        return old.scheme?.lowercased() == new.scheme?.lowercased()
            && oldHost.lowercased() == newHost.lowercased()
            && port(old) == port(new)
            && old.user == new.user && old.password == new.password
    }
}
