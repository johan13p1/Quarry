import Foundation

enum QuarryError: LocalizedError {
    case noModelSelected
    case missingAPIKey(model: String)
    case http(status: Int, body: String)
    case decoding(String)
    case permissionDenied(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .noModelSelected:
            return "No model selected. Add one in the bar below."
        case .missingAPIKey(let model):
            return "No API key stored for “\(model)”."
        case .http(let status, let body):
            return "API error \(status): \(body)"
        case .decoding(let detail):
            return "Could not read the response: \(detail)"
        case .permissionDenied(let what):
            return "Denied: \(what)"
        case .cancelled:
            return "Cancelled."
        }
    }
}
