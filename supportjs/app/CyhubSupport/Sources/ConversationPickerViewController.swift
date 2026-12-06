// Conversation picker for the manual support inbox.

import UIKit

final class ConversationPickerViewController: UITableViewController {

    struct Item {
        let convId: String
        let username: String
        let preview: String
        let unread: Int
    }

    private let items: [Item]
    private let onPick: (Item) -> Void

    init(items: [Item], onPick: @escaping (Item) -> Void) {
        self.items = items
        self.onPick = onPick
        super.init(style: .plain)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Conversations"
        view.backgroundColor = ChatTheme.bg
        tableView.backgroundColor = ChatTheme.bg
        tableView.separatorColor = ChatTheme.line
        tableView.rowHeight = 64

        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = ChatTheme.surface
        appearance.titleTextAttributes = [.foregroundColor: ChatTheme.text]
        navigationItem.standardAppearance = appearance
        navigationItem.scrollEdgeAppearance = appearance
        navigationController?.navigationBar.tintColor = ChatTheme.accent

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close, target: self, action: #selector(close))
    }

    @objc private func close() { dismiss(animated: true) }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        items.count
    }

    override func tableView(_ tableView: UITableView,
                            cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        let item = items[indexPath.row]
        cell.backgroundColor = ChatTheme.bg
        cell.selectionStyle = .default
        cell.textLabel?.text = item.unread > 0
            ? "\(item.username)   • \(item.unread) new"
            : item.username
        cell.textLabel?.textColor = ChatTheme.text
        cell.textLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        cell.detailTextLabel?.text = item.preview
        cell.detailTextLabel?.textColor = ChatTheme.muted
        cell.detailTextLabel?.font = .systemFont(ofSize: 12)
        cell.detailTextLabel?.lineBreakMode = .byTruncatingTail
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        let item = items[indexPath.row]
        dismiss(animated: true) { self.onPick(item) }
    }
}
