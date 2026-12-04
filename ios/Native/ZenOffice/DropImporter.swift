import Foundation
import UIKit
import UniformTypeIdentifiers

enum DropImporter {
    /// Copies inside the provider callback: temporary provider URLs cease to be valid afterwards.
    static func stage(_ provider: NSItemProvider) async throws -> URL {
        let fileURL = UTType.fileURL.identifier
        guard let type = provider.registeredTypeIdentifiers.first(where: {
            $0 != fileURL && UTType($0)?.conforms(to: .data) == true
        }) else {
            guard provider.hasItemConformingToTypeIdentifier(fileURL) else {
                throw BridgeError.message("拖入的对象不是可导入文件")
            }
            return try await withCheckedThrowingContinuation { continuation in
                provider.loadItem(forTypeIdentifier: fileURL, options: nil) { item, error in
                    let url = (item as? URL) ?? (item as? Data).flatMap {
                        URL(dataRepresentation: $0, relativeTo: nil)
                    }
                    guard let url, url.isFileURL else {
                        continuation.resume(throwing: error ?? BridgeError.message("无法读取拖入的文件地址"))
                        return
                    }
                    continuation.resume(with: Result { try copy(url, suggested: provider.suggestedName) })
                }
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                guard let url else { continuation.resume(throwing: error ?? BridgeError.message("无法读取拖入的文件")); return }
                continuation.resume(with: Result { try copy(url, suggested: provider.suggestedName) })
            }
        }
    }

    private static func copy(_ url: URL, suggested: String?) throws -> URL {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw BridgeError.message("请选择文件")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("zenoffice-drop-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var name = URL(fileURLWithPath: suggested ?? url.lastPathComponent).lastPathComponent
        if ["", "/", ".", ".."].contains(name) { name = url.lastPathComponent }
        if URL(fileURLWithPath: name).pathExtension.isEmpty && !url.pathExtension.isEmpty { name += "." + url.pathExtension }
        let staged = directory.appendingPathComponent(name)
        do {
            try FileManager.default.copyItem(at: url, to: staged)
            return staged
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}
