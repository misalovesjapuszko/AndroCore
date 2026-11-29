import UIKit

final class SettingsController: UITableViewController {
    private var draft = GuestSettings.load()
    private let rom: URL
    private let state: URL
    private let openWebsite: (URL, @escaping (String?) -> Void) -> Void
    private let densityValues = [0, 240, 320, 440, 560]

    init(rom: URL, state: URL, openWebsite: @escaping (URL, @escaping (String?) -> Void) -> Void) {
        self.rom = rom
        self.state = state
        self.openWebsite = openWebsite
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Settings"
        overrideUserInterfaceStyle = .dark
        view.tintColor = BootSplashView.accentColor
        tableView.backgroundColor = BootSplashView.canvasColor
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancel))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Save", style: .done, target: self, action: #selector(save))
        tableView.keyboardDismissMode = .interactive
    }

    @objc private func cancel() { dismiss(animated: true) }
    @objc private func save() {
        view.endEditing(true)
        do {
            try draft.save()
            dismiss(animated: true)
        } catch { showMessage("Couldn’t save", error.localizedDescription) }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 5 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        [2, 1, 5, 3, 2][section]
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        ["Display", "Device", "Device identity", "Features", "Tools"][section]
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        ["Changes apply after you fully close and reopen AndroCore. Lower resolution reduces Android’s rendering workload; Automatic density keeps the interface at a similar size.",
         "The name shown in Android’s device settings.",
         "Override Android’s model and manufacturer labels. This does not change the Android version or add hardware capabilities.",
         "Bluetooth hardware is unavailable in this runtime; disabling its service avoids repeated crashes. Re-enabling the service does not turn Bluetooth on.",
         "Browse Android’s data and system image, or send a website to the Android browser after boot."][section]
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = indexPath.row
        switch indexPath.section {
        case 0:
            let cell = valueCell(row == 0 ? "Resolution" : "Density",
                                 row == 0 ? draft.resolution.title : densityTitle(draft.density))
            return cell
        case 1: return fieldCell("Device name", value: draft.deviceName, tag: 0)
        case 2:
            if row == 0 { return toggleCell("Spoof device identity", on: draft.spoofDevice, tag: 0) }
            let names = ["Model", "Manufacturer", "Brand", "Device codename"]
            let values = [draft.model, draft.manufacturer, draft.brand, draft.device]
            return fieldCell(names[row-1], value: values[row-1], tag: row, enabled: draft.spoofDevice)
        case 3:
            let names = ["Disable Bluetooth service", "Disable animations", "Disable location"]
            let values = [draft.disableBluetooth, draft.disableAnimations, draft.disableLocation]
            return toggleCell(names[row], on: values[row], tag: row+1)
        default:
            let cell = valueCell(row == 0 ? "Browse Android files" : "Open website in Android", nil)
            cell.imageView?.image = UIImage(systemName: row == 0 ? "folder" : "globe")
            return cell
        }
    }

    private func densityTitle(_ density: Int) -> String { density == 0 ? "Automatic" : "\(density) dpi" }
    private func valueCell(_ title: String, _ value: String?) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.textLabel?.text = title
        cell.detailTextLabel?.text = value
        cell.detailTextLabel?.numberOfLines = 2
        cell.accessoryType = .disclosureIndicator
        return cell
    }
    private func toggleCell(_ title: String, on: Bool, tag: Int) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.textLabel?.text = title
        cell.textLabel?.numberOfLines = 0
        let toggle = UISwitch()
        toggle.isOn = on
        toggle.tag = tag
        toggle.onTintColor = BootSplashView.accentColor
        toggle.accessibilityLabel = title
        toggle.addTarget(self, action: #selector(toggleChanged(_:)), for: .valueChanged)
        cell.accessoryView = toggle
        cell.selectionStyle = .none
        return cell
    }
    private func fieldCell(_ title: String, value: String, tag: Int, enabled: Bool = true) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.textLabel?.text = title
        cell.textLabel?.textColor = enabled ? .label : .tertiaryLabel
        cell.textLabel?.numberOfLines = 0
        let field = UITextField(frame: CGRect(x: 0, y: 0, width: min(190, tableView.bounds.width * 0.44), height: 36))
        field.text = value
        field.tag = tag
        field.isEnabled = enabled
        field.textAlignment = .right
        field.textColor = enabled ? .secondaryLabel : .tertiaryLabel
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.adjustsFontSizeToFitWidth = true
        field.minimumFontSize = 12
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.returnKeyType = .done
        field.accessibilityLabel = title
        field.addTarget(self, action: #selector(textChanged(_:)), for: .editingChanged)
        field.addTarget(self, action: #selector(endEditing(_:)), for: .editingDidEndOnExit)
        cell.accessoryView = field
        cell.selectionStyle = .none
        return cell
    }
    @objc private func textChanged(_ field: UITextField) {
        switch field.tag {
        case 0: draft.deviceName = field.text ?? ""
        case 1: draft.model = field.text ?? ""
        case 2: draft.manufacturer = field.text ?? ""
        case 3: draft.brand = field.text ?? ""
        default: draft.device = field.text ?? ""
        }
    }
    @objc private func endEditing(_ field: UITextField) { field.resignFirstResponder() }
    @objc private func toggleChanged(_ toggle: UISwitch) {
        switch toggle.tag {
        case 0:
            view.endEditing(true)
            draft.spoofDevice = toggle.isOn
            tableView.reloadSections(IndexSet(integer: 2), with: .none)
        case 1: draft.disableBluetooth = toggle.isOn
        case 2: draft.disableAnimations = toggle.isOn
        default: draft.disableLocation = toggle.isOn
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        view.endEditing(true)
        if indexPath.section == 0 {
            let isResolution = indexPath.row == 0
            let sheet = UIAlertController(title: isResolution ? "Resolution" : "Display density", message: nil, preferredStyle: .actionSheet)
            if isResolution {
                for value in GuestSettings.Resolution.allCases {
                    sheet.addAction(UIAlertAction(title: value.title, style: .default) { [weak self] _ in
                        self?.draft.resolution = value
                        self?.tableView.reloadSections(IndexSet(integer: 0), with: .none)
                    })
                }
            } else {
                for value in densityValues {
                    sheet.addAction(UIAlertAction(title: densityTitle(value), style: .default) { [weak self] _ in
                        self?.draft.density = value
                        self?.tableView.reloadSections(IndexSet(integer: 0), with: .none)
                    })
                }
            }
            showSheet(sheet, at: indexPath)
        } else if indexPath.section == 4 {
            if indexPath.row == 0 { browseFiles(at: indexPath) } else { requestWebsite() }
        }
    }

    private func browseFiles(at indexPath: IndexPath) {
        let sheet = UIAlertController(title: "Android files", message: "Choose a folder to browse.", preferredStyle: .actionSheet)
        let roots = [("Shared storage", state.appendingPathComponent("data/media/0")),
                     ("Android data", state.appendingPathComponent("data")), ("System image", rom)]
        for (title, url) in roots {
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.navigationController?.pushViewController(GuestFilesController(root: url, title: title), animated: true)
            })
        }
        showSheet(sheet, at: indexPath)
    }
    private func showSheet(_ sheet: UIAlertController, at indexPath: IndexPath) {
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = tableView
        sheet.popoverPresentationController?.sourceRect = tableView.rectForRow(at: indexPath)
        present(sheet, animated: true)
    }
    private func requestWebsite() {
        let alert = UIAlertController(title: "Open in Android", message: "Enter a website address.", preferredStyle: .alert)
        alert.addTextField {
            $0.placeholder = "https://example.com"
            $0.keyboardType = .URL
            $0.autocapitalizationType = .none
            $0.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Open", style: .default) { [weak self, weak alert] _ in
            guard let self else { return }
            var text = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !text.contains("://") { text = "https://" + text }
            guard var parts = URLComponents(string: text),
                  ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
                  let host = parts.host, !host.isEmpty else {
                self.showMessage("Invalid address", "Enter an HTTP or HTTPS website address.")
                return
            }
            parts.scheme = parts.scheme?.lowercased()
            guard let url = parts.url else { return }
            self.openWebsite(url) { [weak self] error in
                self?.showMessage(error == nil ? "Request sent" : "Couldn’t open website",
                                  error ?? "Close Settings to view the Android browser. Browser errors appear in Log.")
            }
        })
        present(alert, animated: true)
    }
    private func showMessage(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        if let current = presentedViewController {
            current.dismiss(animated: true) { self.present(alert, animated: true) }
        } else {
            present(alert, animated: true)
        }
    }
}
