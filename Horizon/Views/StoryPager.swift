import SwiftUI
import UIKit

/// Swiping sideways moves between stories. Only the pages next to the one on screen are
/// kept, because each holds a whole web page.
struct StoryPager: UIViewControllerRepresentable {
    var uids: [String]
    @Binding var index: Int
    var page: (String) -> AnyView

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal,
                                         options: [.interPageSpacing: 16])
        pager.dataSource = context.coordinator
        pager.delegate = context.coordinator
        pager.view.backgroundColor = .clear
        pager.setViewControllers([context.coordinator.make(index)], direction: .forward, animated: false)
        return pager
    }

    func updateUIViewController(_ pager: UIPageViewController, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let shown = (pager.viewControllers?.first as? Page)?.index, shown != index, !coordinator.isSwiping else { return }
        pager.setViewControllers([coordinator.make(index)], direction: index > shown ? .forward : .reverse,
                                 animated: !UIAccessibility.isReduceMotionEnabled)
    }

    final class Page: UIHostingController<AnyView> {
        var index = 0
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: StoryPager
        var isSwiping = false

        init(_ parent: StoryPager) { self.parent = parent }

        func make(_ index: Int) -> Page {
            let page = Page(rootView: parent.page(parent.uids[index]))
            page.index = index
            page.view.backgroundColor = .clear
            return page
        }

        func pageViewController(_ pager: UIPageViewController, viewControllerBefore controller: UIViewController) -> UIViewController? {
            guard let index = (controller as? Page)?.index, index > 0 else { return nil }
            return make(index - 1)
        }

        func pageViewController(_ pager: UIPageViewController, viewControllerAfter controller: UIViewController) -> UIViewController? {
            guard let index = (controller as? Page)?.index, index + 1 < parent.uids.count else { return nil }
            return make(index + 1)
        }

        func pageViewController(_ pager: UIPageViewController, willTransitionTo pending: [UIViewController]) { isSwiping = true }

        func pageViewController(_ pager: UIPageViewController, didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            isSwiping = false
            if completed, let index = (pager.viewControllers?.first as? Page)?.index { parent.index = index }
        }
    }
}
