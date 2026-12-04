import UIKit
import UniformTypeIdentifiers

@MainActor
final class FileBrowser: UITableViewController {
    let store: DocumentStore
    let open: (URL) -> Void
    private var changes: DispatchSourceFileSystemObject?
    var files: [URL] = []
    init(store: DocumentStore, open: @escaping (URL) -> Void) {
        self.store = store; self.open = open; super.init(style: .insetGrouped)
        title = "本机文稿"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func viewDidLoad() {
        super.viewDidLoad(); tableView.accessibilityIdentifier = "imported-files"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { _ in self.dismiss(animated: true) })
        refreshControl = UIRefreshControl()
        refreshControl?.addTarget(self, action: #selector(reloadFiles), for: .valueChanged)
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let descriptor = Darwin.open(store.root.path, O_EVTONLY)
        if descriptor >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename], queue: .main)
            source.setEventHandler { [weak self] in self?.reloadFiles() }
            source.setCancelHandler { Darwin.close(descriptor) }
            changes = source
            source.resume()
        }
        reloadFiles()
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        changes?.cancel()
        changes = nil
    }
    @objc private func reloadFiles() {
        defer { tableView.reloadData(); refreshControl?.endRefreshing() }
        contentUnavailableConfiguration = nil
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(at: store.root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        } catch {
            files = []
            var config = UIContentUnavailableConfiguration.empty()
            config.text = "无法读取文稿目录"
            config.secondaryText = error.localizedDescription
            contentUnavailableConfiguration = config
            return
        }
        files = entries.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }.sorted { ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) > ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        if files.isEmpty { var config = UIContentUnavailableConfiguration.empty(); config.text = "还没有导入文件"; config.secondaryText = "从“文件”App 拖入，或点击“打开”选择文件。"; contentUnavailableConfiguration = config }
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { files.count }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let url = files[indexPath.row], cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.text = url.lastPathComponent
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        cell.detailTextLabel?.text = "\(url.pathExtension.uppercased()) · \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) · 已保存在本机"
        cell.accessoryType = .disclosureIndicator; cell.imageView?.image = UIImage(systemName: "doc.text")
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let url = files[indexPath.row]; dismiss(animated: true) { self.open(url) }
    }
}

extension WorkspaceController: UIDropInteractionDelegate {
    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        session.hasItemsConforming(toTypeIdentifiers: [UTType.fileURL.identifier, UTType.data.identifier])
    }
    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        status.text = "松开以导入文件，原文件保持不变"
        return UIDropProposal(operation: .copy)
    }
    func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) { status.text = "可从“文件”App 或通用控制拖入文稿" }
    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        status.text = "正在导入 \(session.items.count) 个文件…"
        for item in session.items {
            Task { @MainActor in
                do {
                    let staged = try await DropImporter.stage(item.itemProvider)
                    defer { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
                    self.importDocument(staged)
                } catch { self.error(error.localizedDescription) }
            }
        }
    }
    @objc func showFiles() {
        let browser = FileBrowser(store: store) { url in
            self.openStoredDocument(url)
        }
        let navigation = UINavigationController(rootViewController: browser); navigation.modalPresentationStyle = .formSheet; present(navigation, animated: true)
    }
}
