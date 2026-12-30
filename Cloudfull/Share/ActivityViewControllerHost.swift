//
//  ActivityViewControllerHost.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import UIKit

/// A zero-size host that presents and dismisses the system share sheet
/// from `ShareCoordinator.presentedShare`. A `UIActivityViewController`
/// inside a SwiftUI `.sheet` shows as a sheet inside a sheet, so this
/// presents from a bare `UIViewController`. `FeedView` and
/// `PhotoFeedView` each mount it with `frame(width: 0, height: 0)` and
/// `accessibilityIdentifier("share_sheet_host")`.
struct ActivityViewControllerHost: UIViewControllerRepresentable {
    @ObservedObject var coordinator: ShareCoordinator

    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    /// Guards on `presentedViewController == nil`. This stops a re-render,
    /// for example a `@Published` change from progress elsewhere in the
    /// feed, from ever double-presenting the sheet. Dismisses only the
    /// activity controller this host itself presented, never any other
    /// sheet the app might have up.
    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        update(uiViewController, delegate: context.coordinator)
    }

    /// Something else is on screen (the price of path B can come up while a share is still being prepared): try again
    /// every half second until it is gone, or the share is.
    private func retryLater(_ host: UIViewController, delegate: PresentationDelegate) {
        guard !delegate.isRetrying else { return }
        delegate.isRetrying = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak host] in
            delegate.isRetrying = false
            guard let host, host.viewIfLoaded?.window != nil else { return }
            update(host, delegate: delegate)
        }
    }

    private func update(_ uiViewController: UIViewController, delegate: PresentationDelegate) {
        if let share = coordinator.presentedShare {
            if let other = uiViewController.presentedViewController {
                if !(other is UIActivityViewController) { retryLater(uiViewController, delegate: delegate) }
                return
            }
            let activity = AddToAlbumActivity()
            let controller = UIActivityViewController(activityItems: share.activityItems, applicationActivities: share.isWalkthrough ? [] : [activity])
            controller.excludedActivityTypes = [
                .assignToContact, .addToReadingList, .print, .openInIBooks,
                .markupAsPDF, .saveToCameraRoll
            ]
            controller.completionWithItemsHandler = { [weak coordinator] activityType, completed, _, _ in
                coordinator?.shareSheetFinished(activityType: activityType, completed: completed)
            }
            controller.view.accessibilityIdentifier = "share_sheet"
            // On this iOS version, a compact single-item activity card is
            // not the classic UIKit popover that adapts away on compact
            // width. It stays a true popover on iPhone too, anchored to
            // `sourceView` and `sourceRect`. Setting
            // `modalPresentationStyle = .pageSheet` alone does nothing,
            // and no `UIPopoverPresentationControllerDelegate` adaptation
            // call ever fires for it.
            //
            // Anchor the popover low on the screen. `sourceView` is a
            // zero-size host. Its origin follows the feed's `ZStack`
            // alignment, which is the top of the screen in
            // `PhotoFeedView`. This code converts a point at the true
            // bottom-center of the window into this view's own
            // coordinate space, and uses that as `sourceRect`. The card
            // then anchors there regardless of where the host view
            // itself sits, on either feed.
            controller.modalPresentationStyle = .pageSheet
            if let popover = controller.popoverPresentationController {
                let anchorView = uiViewController.view!
                popover.sourceView = anchorView
                if let window = anchorView.window {
                    let bottomCenter = anchorView.convert(
                        CGPoint(x: window.bounds.midX, y: window.bounds.maxY),
                        from: window
                    )
                    popover.sourceRect = CGRect(origin: bottomCenter, size: .zero)
                }
                popover.permittedArrowDirections = []
                popover.delegate = delegate
            }
            uiViewController.present(controller, animated: true) { [weak coordinator] in
                coordinator?.sheetDidPresent()
            }
        } else if uiViewController.presentedViewController is UIActivityViewController {
            uiViewController.dismiss(animated: true)
        }
    }

    func makeCoordinator() -> PresentationDelegate { PresentationDelegate() }

    /// A safeguard beyond this iOS version (see the popover comment in
    /// `updateUIViewController`). The compact activity card never
    /// actually asks this delegate. But a future OS release, an iPad
    /// build, or a different activity item type might restore the
    /// classic adaptive popover behavior. This forces that case to a
    /// sheet too.
    final class PresentationDelegate: NSObject, UIPopoverPresentationControllerDelegate {
        var isRetrying = false

        func adaptivePresentationStyle(for controller: UIPresentationController) -> UIModalPresentationStyle {
            .pageSheet
        }

        func adaptivePresentationStyle(
            for controller: UIPresentationController,
            traitCollection: UITraitCollection
        ) -> UIModalPresentationStyle {
            .pageSheet
        }
    }
}
