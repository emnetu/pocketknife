import Foundation
import FoundationModels
import Registry

/// Apple's model on this Mac, behind the same door as the signed-in ones. Nothing is sent anywhere, and there's nothing to sign in to.
public struct MacProvider: AIProvider {
    public let id = "mac", name = "This Mac"
    public init() {}
    public func status() async -> AIStatus { Writer.macProblem == nil ? .signedIn(as: nil) : .missing }
    public func signIn() async throws { if let why = Writer.macProblem { throw AIFailure.said(why) } }

    public func reply(to prompt: AIPrompt) async throws -> Data {
        guard #available(macOS 26, *) else { throw AIFailure.said(Writer.macProblem ?? "") }
        guard let form = try? JSONSerialization.jsonObject(with: Data(prompt.schema.utf8)) as? [String: Any] else { throw AIFailure.unreadable }
        do { return Data(try await Writer.fill(Self.form(form, "Reply"), prompt.instructions, prompt.data).jsonString.utf8) }
        catch let problem as Problem { throw AIFailure.said(problem.errorDescription ?? "Apple's model couldn't answer.") }
    }

    /// Turns the shape the other providers get into one Apple's model can be held to.
    @available(macOS 26, *)
    static func form(_ shape: [String: Any], _ name: String) -> DynamicGenerationSchema {
        if let values = shape["enum"] as? [String] { return DynamicGenerationSchema(name: name, anyOf: values) }
        if let ways = shape["anyOf"] as? [[String: Any]] {
            let real = ways.filter { $0["type"] as? String != "null" }
            return real.count == 1 ? form(real[0], name) : DynamicGenerationSchema(name: name, anyOf: real.enumerated().map { form($1, "\(name)\($0)") })
        }
        if let types = (shape["type"] as? [String])?.filter({ $0 != "null" }) {
            return types.count == 1 ? form(shape.merging(["type": types[0]]) { $1 }, name) : DynamicGenerationSchema(name: name, anyOf: types.map { form(["type": $0], name) })
        }
        switch shape["type"] as? String {
        case "object":
            let parts = shape["properties"] as? [String: [String: Any]] ?? [:], order = shape["required"] as? [String] ?? parts.keys.sorted()
            return DynamicGenerationSchema(name: name, properties: order.compactMap { key in parts[key].map { .init(name: key, description: $0["description"] as? String, schema: form($0, name + key.prefix(1).uppercased() + key.dropFirst()), isOptional: mayBeEmpty($0)) } })
        case "array": return DynamicGenerationSchema(arrayOf: form(shape["items"] as? [String: Any] ?? ["type": "string"], name + "Item"), maximumElements: 12)
        case "integer": return DynamicGenerationSchema(type: Int.self)
        case "number": return DynamicGenerationSchema(type: Double.self)
        case "boolean": return DynamicGenerationSchema(type: Bool.self)
        default: return DynamicGenerationSchema(type: String.self)
        }
    }
    private static func mayBeEmpty(_ shape: [String: Any]) -> Bool { (shape["type"] as? [String])?.contains("null") == true || (shape["anyOf"] as? [[String: Any]])?.contains { $0["type"] as? String == "null" } == true }
}
