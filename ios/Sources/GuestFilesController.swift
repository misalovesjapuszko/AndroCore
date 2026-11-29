import UIKit
import QuickLook

/// Read-only access to the host directories backing Android's data and ROM.
final class GuestFilesController: UITableViewController, QLPreviewControllerDataSource {
    private let root: URL
    private let directory: URL
    private var entries: [URL] = []
    private var previewURL: URL?

    init(root: URL, directory: URL? = nil, title: String) {
        self.root = root.resolvingSymlinksInPath().standardizedFileURL
        self.directory = (directory ?? root).resolvingSymlinksInPath().standardizedFileURL
        super.init(style: .insetGrouped)
        self.title = title
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        do {
            entries = try FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [])
            entries.sort {
                let lhs = (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                let rhs = (try? $1.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                return lhs == rhs ? $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending : lhs
            }
            if entries.isEmpty { showMessage("This folder is empty.") }
        } catch {
            showMessage("This folder is not available yet. Android may still be starting.")
        }
    }

    private func showMessage(_ text: String) {
        let label = UILabel()
        label.text = text
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        label.textAlignment = .center
        tableView.backgroundView = label
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { entries.count }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "Read only · Android may update these files while running."
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        let url = entries[indexPath.row]
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        cell.textLabel?.text = url.lastPathComponent
        cell.imageView?.image = UIImage(systemName: values?.isDirectory == true ? "folder" : "doc")
        cell.detailTextLabel?.text = values?.isSymbolicLink == true ? "Symbolic link" : nil
        cell.accessoryType = .disclosureIndicator
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let url = entries[indexPath.row].resolvingSymlinksInPath().standardizedFileURL
        guard url.path == root.path || url.path.hasPrefix(root.path + "/") else {
            let alert = UIAlertController(title: "Link outside this folder", message: "Open the matching Android file root from Settings instead.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
            return
        }
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            navigationController?.pushViewController(GuestFilesController(root: root, directory: url, title: url.lastPathComponent), animated: true)
        } else if QLPreviewController.canPreview(url as NSURL) {
            previewURL = url
            let preview = QLPreviewController()
            preview.dataSource = self
            navigationController?.pushViewController(preview, animated: true)
        } else {
            let alert = UIAlertController(title: "Preview unavailable", message: "This file format cannot be previewed on iOS.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
        }
    }
    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { previewURL == nil ? 0 : 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        previewURL! as NSURL
    }
}
