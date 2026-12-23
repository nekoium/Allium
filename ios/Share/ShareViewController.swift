import UIKit

final class ShareViewController: UIViewController {
  private let add = UIButton(type: .system)
  private let cancel = UIButton(type: .system)
  private let label = UILabel()
  private var pending: [NSItemProvider] = []

  override func viewDidLoad() {
    super.viewDidLoad()
    pending = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
    view.backgroundColor = .systemBackground
    label.text = "Import when you next open Allium"
    label.textAlignment = .center
    label.numberOfLines = 0
    add.configuration = .filled()
    add.tintColor = UIColor(red: 0.38, green: 0.24, blue: 0.54, alpha: 1)
    add.setTitle("Add to Allium", for: .normal)
    add.addTarget(self, action: #selector(send), for: .touchUpInside)
    cancel.setTitle("Cancel", for: .normal)
    cancel.addTarget(self, action: #selector(close), for: .touchUpInside)
    let stack = UIStackView(arrangedSubviews: [label, add, cancel])
    stack.axis = .vertical
    stack.spacing = 16
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
      stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor)
    ])
  }

  #if ALLIUM_SMOKE && !ALLIUM_EXTENSION
  // The disposable simulator build also compiles this controller into Runner.
  // Exercise its real Add action without relying on a system share-sheet tap.
  private var fixture: ((Bool) -> Void)?
  func submitFixture(_ providers: [NSItemProvider], completion: @escaping (Bool) -> Void) {
    loadViewIfNeeded()
    pending = providers
    fixture = completion
    add.sendActions(for: .touchUpInside)
  }
  #endif

  @objc private func close() {
    #if ALLIUM_SMOKE && !ALLIUM_EXTENSION
    if let fixture { self.fixture = nil; fixture(true); return }
    #endif
    extensionContext?.completeRequest(returningItems: nil)
  }

  @objc private func send() {
    add.isEnabled = false
    cancel.isEnabled = false
    guard let root = InboxImport.shared, !pending.isEmpty else { failed(); return }
    label.text = "Preparing…"
    InboxImport.load(pending.removeFirst(), into: root) { url in
      DispatchQueue.main.async {
        guard url != nil else { self.failed(); return }
        if self.pending.isEmpty { self.close() } else { self.send() }
      }
    }
  }

  private func failed() {
    #if ALLIUM_SMOKE && !ALLIUM_EXTENSION
    if let fixture { self.fixture = nil; fixture(false); return }
    #endif
    label.text = "Could not add this item. Try Attach in Allium."
    cancel.setTitle("Close", for: .normal)
    cancel.isEnabled = true
  }
}
