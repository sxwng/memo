import Combine
import Foundation
import MemoShared

/// Asks whether images that notes use, but that are somewhere else in Memos, should move to imgs. They mostly came with notes
/// from another app, which may still be in use, so nothing moves by itself. Each folder of images is asked about until there
/// is an answer, and after a no not again. Images that no note uses aren't mentioned: code may have made them.
final class ImageOffer {
    /// It only asks once nothing has changed for this long, since more may still be arriving. The tests make it shorter.
    static var wait: TimeInterval = 2
    private unowned let workspace: Workspace
    private var watching: AnyCancellable?
    private var waiting = false
    /// The images there were at the last look, the ones the question is about, and the question.
    private var last: [String] = [], asked: [String] = [], question: UUID?

    init(_ workspace: Workspace) {
        self.workspace = workspace
        // Which images notes use is worked out with the links between notes, and a new file alone doesn't start that.
        watching = workspace.library.$images.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self else { return }
            if !self.workspace.library.looseImages().isEmpty { self.workspace.links.refresh() }
            look()
        }
    }

    static func folder(_ image: String) -> String { (image as NSString).deletingLastPathComponent }
    private var found: [String] {
        let library = workspace.library, used = workspace.links.images, settled = workspace.settledImages
        guard library.problem == nil, !used.isEmpty else { return [] }
        return library.looseImages().filter { used.contains($0) && !settled.contains(Self.folder($0)) }
    }
    private var asking: Bool { question != nil && workspace.notice?.id == question }

    /// Something changed, or another message went away.
    func look() {
        let now = found
        if now.isEmpty {
            last = []
            if asking { workspace.notice = nil }
            return
        }
        guard !waiting, !(asking && asked == now) else { return }
        waiting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.wait) { [weak self] in
            guard let self else { return }
            waiting = false
            ask()
        }
    }

    private func ask() {
        let now = found
        guard now == last else { last = now; return look() }
        // Another message is left to be read; look() is called when it goes.
        guard !now.isEmpty, asking || workspace.notice == nil else { return }
        asked = now
        let one = now.count == 1
        let settle = { [weak workspace] in _ = workspace?.settledImages.formUnion(now.map(Self.folder)) }
        let notice = Notice(text: "\(counted(now.count, "image")) in your notes \(one ? "is" : "are") outside \(Library.imageStorage). Moving \(one ? "it" : "them") there won't change how your notes look.",
                            action: (one ? "Move It" : "Move Them", { [weak workspace] in settle(); workspace?.fileImages(only: Set(now)) }), dismissed: settle)
        question = notice.id
        workspace.say(notice)
    }
}
