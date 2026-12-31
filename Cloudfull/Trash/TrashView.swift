//
//  TrashView.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import Foundation
import UIKit
import AVFoundation

/// Grid of every item queued for deletion. Restoring an item is instant and
/// local. Only "Empty Bin" touches PhotoKit. It shows one system
/// confirmation for the whole batch. The app does not show its own
/// confirmation in addition to the system one.
///
/// The visual design matches Photos' Recently Deleted screen.
struct TrashView: View {
    @ObservedObject var trashService: TrashService
    /// Drives the Empty Bin paywall cover at the end of `body`.
    @ObservedObject private var entitlements = Entitlements.shared
    @Environment(\.dismiss) private var dismiss
    /// At an accessibility Dynamic Type size, `binChin` drops the
    /// explainer text — the button alone can already need the chin's full
    /// height — and `body` shows it in the scroll content below the grid
    /// instead. See `explainerText`.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ObservedObject private var library = PhotoLibraryService.shared
    /// Path B of the start test: the tip on Empty Bin and the "You cleared" screen. Both stay off on path A.
    @ObservedObject private var startPath = StartPathStore.shared
    @ObservedObject private var nextPlan = NextPlanStore.shared
    @Environment(\.scenePhase) private var scenePhase
    /// The screen after Empty Bin (every empty that freed space). Path B's first empty also holds `startPath.cleared`.
    @State private var clearedContent: ClearedContent?
    @State private var clearedCounter = ClearedCounter()
    /// Waits for the size of the library while "You cleared" is up.
    @State private var planBarTask: Task<Void, Never>?
    @State private var cardWasCounted = false
    @State private var isEmptying = false
    @State private var freedMessage: String?
    /// Net bytes freed by Empty Bin during this visit of the sheet. The rating request waits for the sheet to close.
    @State private var freedBytesThisVisit: Int64 = 0
    /// True when a cell's restore attempt fails, for example a SwiftData
    /// save error on a device with no storage left. A failed restore in any
    /// cell sets it. The next successful restore in any cell clears it.
    /// Leaving this sheet also clears it. To retry, the user taps the cell
    /// again.
    @State private var restoreFailed = false
    /// Set when the user taps a cell, so the tap opens a preview instead of
    /// restoring the item immediately. Uses the same `Identifiable`-wrapper
    /// pattern as `FeedView.ShrinkTarget`.
    @State private var previewTarget: PreviewTarget?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    private struct PreviewTarget: Identifiable {
        let id: String // assetKey
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    if trashService.count > 0 || freedMessage != nil || restoreFailed || trashService.reclaimedBytes > 0 {
                        headerCount
                    }
                    if !trashService.entries.isEmpty, let card = binCard {
                        BinGoalCard(card: card, pendingBytes: effectivePending)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 12)
                            .onAppear {
                                guard !cardWasCounted else { return }
                                cardWasCounted = true
                                Usage.shared.binCardShown()
                            }
                    }

                    // Not while Empty Bin still works: the rows are gone, but the screen is not finished.
                    if Self.showsEmptyState(hasEntries: !trashService.entries.isEmpty, isEmptying: isEmptying) {
                        ContentUnavailableView(
                            "Bin Is Empty",
                            systemImage: "trash",
                            description: Text("Your pending deletes show up here. You will need to regularly empty the bin to recover your iCloud storage.")
                        )
                        .padding(.top, 40)
                        .accessibilityIdentifier("trash_empty_state")
                    } else {
                        // Two sections so a shrunk original never reads as
                        // an unrequested delete: plan.md #26. A user who
                        // shrinks a video and then opens the bin sees why
                        // the original is sitting there, instead of
                        // wondering what the app is deleting on its own.
                        // `replacementBytes > 0` is the only signal this
                        // needs — see `TrashEntry.replacementBytes`.
                        if !deletedEntries.isEmpty {
                            sectionHeader(String(localized: "Deleted"))
                            grid(for: deletedEntries)
                        }
                        if !shrunkEntries.isEmpty {
                            sectionHeader(String(localized: "Shrunk"))
                                .padding(.top, deletedEntries.isEmpty ? 0 : 8)
                            shrunkExplainer
                            grid(for: shrunkEntries)
                        }

                        // `binChin` carries this explainer at every other
                        // Dynamic Type size. At an accessibility size, the
                        // chin drops it (see `binChin`), and it shows here
                        // instead, below the grid, so it never fights the
                        // button for the chin's fixed height. Exactly one
                        // copy of `explainerText` is ever in the tree.
                        if dynamicTypeSize.isAccessibilitySize {
                            explainerText
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 24)
                                .padding(.top, 20)
                                .padding(.bottom, 12)
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            // A solid chin, not the old `.bottomBar` toolbar item. Shown
            // only while the bin holds something, so Empty Bin cannot land
            // on top of a bright photo behind it, and its explainer stays
            // on screen instead of scrolling away. `EmptyView()` when the
            // bin is empty adds no inset, so the empty state's layout is
            // unchanged.
            .safeAreaInset(edge: .bottom) {
                // Stays while Empty Bin works, so "Emptying…" stays on screen.
                if !Self.showsEmptyState(hasEntries: !trashService.entries.isEmpty, isEmptying: isEmptying) {
                    binChin
                }
            }
            // Lets the chin leave smoothly once the bin is empty, the same
            // way `freedMessage` fades in after an empty. Keyed to
            // `entries.isEmpty` and `isEmptying` only, so a plain restore — which never
            // flips that value unless it is the last item — is not swept
            // into the animation; the grid still updates instantly, as
            // before.
            .animation(.default, value: trashService.entries.isEmpty)
            .animation(.default, value: isEmptying)
            // Disables the whole grid, including every restore button, for
            // the entire batch delete, not only the Empty Bin button.
            // Without this, a restore tapped while `emptyBin()` awaits
            // `PHPhotoLibrary.performChanges` removes the row from the queue
            // while PhotoKit is still deleting the asset. The app then shows
            // the item as restored, but PhotoKit still deletes it.
            .disabled(isEmptying)
            .navigationTitle("Bin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .disabled(isEmptying)
                }
            }
        }
        // After every Empty Bin that freed space: what was cleared and the next stop, as a full screen (owner,
        // 2026-12-30). The bin sheet presents it, so closing the sheet takes it along.
        .fullScreenCover(item: $clearedContent) { content in
            YouClearedView(content: content, onKeepGoing: closeCleared, onShown: clearedScreenShown)
        }
        // The bin is dark. Without this the sheet turned light for a moment while the light "You cleared" screen closed.
        .preferredColorScheme(.dark)
        .presentationDragIndicator(clearedContent == nil && startPath.cleared == nil ? .visible : .hidden)
        // The batch delete is irreversible once it starts. A swipe dismiss
        // during the delete lets the user believe they can still restore
        // an item that PhotoKit is about to delete.
        .interactiveDismissDisabled(isEmptying || startPath.cleared != nil || clearedContent != nil)
        // Limited access (1.3.8): count the rows whose asset is not shared.
        .task(id: "\(trashService.entries.count)-\(library.authStatus.rawValue)") {
            await trashService.refreshNotSharedCount()
        }
        // The failed-restore banner applies only to one visit of this sheet.
        // Leaving the sheet clears it, so a stale message does not appear
        // the next time the bin opens.
        .onAppear {
            startPath.binSheetIsUp = true
            BinTipStore.shared.binOpened()
            // The estimate runs in the background. The bin never waits for it.
            nextPlan.startEstimate()
        }
        .onDisappear {
            startPath.binSheetIsUp = false
            clearedScreenEnds()
            nextPlan.binClosed()
            restoreFailed = false
            // Safety net: the sheet went away without Continue on "You cleared". No effect on path A.
            startPath.clearedClosed()
            // The sheet is closing after an Empty Bin that freed bytes: a success moment (the policy checks the size).
            if freedBytesThisVisit > 0 {
                ReviewPrompt.shared.consider(.binEmptied(bytesFreed: freedBytesThisVisit))
                freedBytesThisVisit = 0
            }
        }
        // The app goes away while "You cleared" waits for its plan: the screen was seen, and the visit ends now.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background, clearedContent != nil else { return }
            clearedCounter.closes(clearedContent, nextPlan: nextPlan, usage: Usage.shared)
        }
        .sheet(item: $previewTarget) { target in
            TrashPreviewView(assetKey: target.id, trashService: trashService)
        }
        // Runs each time this sheet appears, because `.sheet(isPresented:)`
        // makes a new `TrashView` each time. It checks which queued assets
        // still exist in the library immediately.
        .task { await trashService.refreshLiveness() }
    }

    // MARK: - After Empty Bin

    /// The bin shows as empty only when it holds nothing and no Empty Bin is still at work.
    nonisolated static func showsEmptyState(hasEntries: Bool, isEmptying: Bool) -> Bool {
        !hasEntries && !isEmptying
    }

    private var effectivePending: Int64 { BinTipRule.effectiveBytes(real: trashService.pendingBytes) }

    private var binCard: NextPlanMath.BinCard? {
        nextPlan.card(reclaimedTotal: trashService.reclaimedBytes, pendingBytes: effectivePending)
    }

    /// Shows the screen after Empty Bin at once. The size of the library can still be on its way: then the plan bar
    /// comes in while the screen is up.
    private func showCleared(bytes: Int64, isEstimated: Bool, firstOfPathB: Bool) {
        planBarTask?.cancel()
        clearedCounter.start()
        var content = makeCleared(bytes: bytes, isEstimated: isEstimated, firstOfPathB: firstOfPathB)
        guard nextPlan.isEstimating,
              nextPlan.mayGetABar(clearedNow: bytes, reclaimedTotal: trashService.reclaimedBytes) else {
            clearedContent = content
            return
        }
        content.planBar = .waiting
        clearedContent = content
        planBarTask = Task {
            await nextPlan.waitForRun()
            guard !Task.isCancelled, let shown = clearedContent, shown.planBar == .waiting else { return }
            let answer = makeCleared(bytes: bytes, isEstimated: isEstimated, firstOfPathB: firstOfPathB)
            if let tier = answer.reachedTier { nextPlan.saveAimIfLarger(tier) }   // the next empty shows "You did it!"
            let filled = shown.filled(with: answer)
            clearedContent = filled
            clearedCounter.changed(filled, nextPlan: nextPlan, usage: Usage.shared)
            #if DEBUG
            DiagnosticsLog.shared.log("EmptyBin", "plan_bar_in_\(filled.screen.kind)")
            #endif
        }
    }

    /// What the screen after Empty Bin says. It is counted only when the screen really shows (`clearedCounter`).
    private func makeCleared(bytes: Int64, isEstimated: Bool, firstOfPathB: Bool) -> ClearedContent {
        var screen = nextPlan.screen(clearedNow: bytes, reclaimedTotal: trashService.reclaimedBytes)
        var reachedTier: ICloudTier?
        if case .reached(let tier, _) = screen {
            if firstOfPathB {
                // The price is next, so "Show me how" has no place here: the bar is full instead. The plan is not used up.
                screen = .plan(tier: tier, toGoBytes: 0, fraction: 1)
                nextPlan.saveAimIfLarger(tier)   // the next empty can still show "You did it!" 
            } else {
                reachedTier = tier
            }
        }
        var band: String?
        switch screen {
        case .plan(_, let toGo, _), .near(_, let toGo, _):
            if toGo > 0 { band = NextPlanMath.toGoBand(bytes: toGo) }
        default: break
        }
        return ClearedContent(bytes: bytes, isEstimated: isEstimated, total: trashService.reclaimedBytes,
                              screen: screen, showsShare: !firstOfPathB,
                              reachedTier: reachedTier, toGoBand: band)
    }

    /// The screen is on screen now: only here the plan is used up and the keys count.
    private func clearedScreenShown() {
        #if DEBUG
        DiagnosticsLog.shared.log("EmptyBin", "cleared_screen_shown")
        #endif
        clearedCounter.shown(clearedContent, nextPlan: nextPlan, usage: Usage.shared)
    }

    /// The screen goes: the plan bar comes no more, and a screen that still waited for it counts now.
    private func clearedScreenEnds() {
        planBarTask?.cancel()
        clearedCounter.closes(clearedContent, nextPlan: nextPlan, usage: Usage.shared)
    }

    /// Keep going. An empty bin closes together with the screen; a bin that still holds something shows again. Path B's
    /// first empty goes on: old B to the price, new B to the screens after it.
    private func closeCleared() {
        clearedScreenEnds()
        let newBGoesOn = startPath.cleared != nil && startPath.isNewB
        // No effect on any other empty. New B: the next screens are up under the bin before it closes.
        startPath.clearedClosed()
        if newBGoesOn || trashService.entries.isEmpty {
            // `clearedContent` stays set: closing only the screen first would show the bin list for a moment.
            dismiss()
        } else {
            clearedContent = nil
        }
    }

    /// A `false` result means the restore save failed, so the row is still
    /// queued. The banner then tells the user to tap the cell again. A
    /// `true` result, from any cell, clears the banner.
    private func handleRestoreResult(_ succeeded: Bool) {
        if succeeded {
            restoreFailed = false
        } else {
            restoreFailed = true
            AccessibilityNotification.Announcement(String(localized: "Couldn't restore that item. Tap it again.")).post()
        }
    }

    // MARK: - Sections

    /// Items the user queued directly: a plain swipe-or-rail delete.
    /// `replacementBytes == 0` is what tells this apart from
    /// `shrunkEntries` — see `TrashEntry.replacementBytes`. Filtering
    /// preserves `trashService.entries`' own newest-first order.
    private var deletedEntries: [TrashEntry] {
        trashService.entries.filter { $0.replacementBytes == 0 }
    }

    /// Originals a shrink replaced with a smaller HD copy, left in the bin
    /// only because the shrink itself queues them. `replacementBytes > 0`
    /// already marks this, so the split needs no new data. Filtering
    /// preserves `trashService.entries`' own newest-first order.
    private var shrunkEntries: [TrashEntry] {
        trashService.entries.filter { $0.replacementBytes > 0 }
    }

    /// One section's grid. `deletedEntries` and `shrunkEntries` each get
    /// their own, so the two never share a row.
    private func grid(for entries: [TrashEntry]) -> some View {
        LazyVGrid(columns: columns, spacing: 2) {
            ForEach(entries, id: \.assetKey) { entry in
                TrashCell(
                    entry: entry,
                    trashService: trashService,
                    onRestoreResult: handleRestoreResult,
                    onPreviewRequested: { Usage.shared.binPreviewOpened(); previewTarget = PreviewTarget(id: entry.assetKey) }
                )
            }
        }
    }

    /// A small, plain title above a section's grid, in the same voice as
    /// a system `List` section header. This screen is a `ScrollView`, not
    /// a `List`, so it draws its own instead of getting one for free.
    private func sectionHeader(_ title: String) -> some View {
        BinSectionHeader(title: title)
    }

    /// Explains the "Shrunk" section once, under its own `sectionHeader`,
    /// not per cell: the small HD copy already exists in Photos, so this
    /// row is not the app deleting something the user did not ask for. A
    /// full-width `secondarySystemBackground` band, edge to edge like the
    /// grid below it, not an inset card. `sectionHeader("Shrunk")` (above,
    /// at this property's call site) carries the "SHRUNK" heading and its
    /// own `.isHeader` trait, as a separate view from this band — the
    /// owner's call, back over a combined heading+note row on one line.
    /// `TrashCell` also keeps its own per-item "Shrunk" badge — the owner
    /// wants that label on every item, so the section header, this band,
    /// and the badge all say the same thing, deliberately.
    private var shrunkExplainer: some View {
        Text("HD copies are already in Photos. These are the full-size originals.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color(uiColor: .secondarySystemBackground))
            .padding(.top, 2)
            .padding(.bottom, 10)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("trash_shrunk_explainer")
    }

    // MARK: - Header count

    private var headerCount: some View {
        VStack(spacing: 2) {
            Text(countLine)
            if let freedMessage {
                Text(freedMessage)
            }
            // reclaimedBytes is the total bytes Empty Bin has freed across
            // all sessions. UI tests find this pill by
            // `shrink_saved_counter`. Do not rename the identifier.
            if trashService.reclaimedBytes > 0 {
                Text("\(Fmt.bytes(trashService.reclaimedBytes)) reclaimed all time")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .feedGlass(in: Capsule())
                    .padding(.top, 4)
                    .accessibilityIdentifier("shrink_saved_counter")
                    .accessibilityLabel("\(Fmt.bytes(trashService.reclaimedBytes)) reclaimed all time, across every bin empty")
            }
            if restoreFailed {
                Text("Couldn't restore that item. Tap it again.")
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("trash_restore_failed")
            }
        }
        .font(.footnote)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        // Do not add an `.accessibilityIdentifier` to this VStack. A
        // container identifier replaces the identifier of each child. It
        // would hide `shrink_saved_counter` on the pill and
        // `trash_restore_failed` on the banner.
        //
        // The same issue applies to `trash_preview_` and `trash_restore_`
        // later in this file.
    }

    /// Builds the count line: "x videos · y photos · <bytes>". It leaves
    /// out a kind with a zero count. It adds "About " before the bytes
    /// when a size is an estimate. Each kind uses singular or plural as
    /// needed.
    private var countLine: String {
        guard trashService.count > 0 else { return "" }
        return BinCountLine.text(
            videoCount: trashService.videoCount,
            photoCount: trashService.photoCount,
            bytes: trashService.pendingBytes,
            estimated: trashService.hasEstimatedSizes
        )
    }

    // MARK: - Empty Bin button

    /// Owner's call: keep the original look — red "Empty Bin" text on a
    /// glass capsule, exactly what the old `.bottomBar` toolbar item drew
    /// (`role: .destructive` + `.tint(.red)`; the bottom bar itself
    /// supplied the glass capsule then). `.buttonStyle(.glass)` supplies
    /// that same capsule explicitly now that this button sits in
    /// `binChin` instead of a toolbar. Full width and `.controlSize(.large)`
    /// carry over from the chin redesign; the color and material are
    /// otherwise unchanged from HEAD.
    private var emptyButton: some View {
        Button(role: .destructive) {
            Task { await performEmpty() }
        } label: {
            // The `.frame(maxWidth: .infinity)` belongs on the label, not
            // only on the button. A button style sizes its background to
            // the label's own reported width; a frame applied outside the
            // button leaves the fill shrink-wrapped around the text,
            // centered in extra empty space instead of actually filling
            // the chin edge to edge.
            Group {
                if isEmptying {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Emptying\u{2026}")
                    }
                } else {
                    Text("Empty Bin")
                }
            }
            .frame(maxWidth: .infinity)
        }
        .emptyBinButtonChrome()
        .disabled(trashService.count == 0 || isEmptying)
        .accessibilityIdentifier("trash_empty")
        .accessibilityLabel("Empty bin")
        .accessibilityHint(trashService.count > 0
            ? String(localized: "Deletes \(trashService.count) videos from Photos. iOS asks you to confirm.")
            : String(localized: "No videos are queued"))
    }

    // MARK: - Bottom chin

    /// "Emptying the bin moves these…" — normally lives in `binChin`.
    /// Extracted so `TrashView.body` can show the same view, carrying the
    /// same `trash_explainer` identifier, in the scroll content instead at
    /// an accessibility Dynamic Type size. Only one of the two call sites
    /// is ever in the tree at once (`binChin`'s and `body`'s conditions on
    /// `dynamicTypeSize.isAccessibilitySize` are exact opposites), so the
    /// identifier always resolves to exactly one element.
    private var explainerText: some View {
        Text("Emptying the bin moves these to Recently Deleted in Photos for up to 30 days. If your iCloud is over its limit, Photos removes them right away and you can't get them back.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)   // wraps under large Dynamic Type instead of clipping
            .accessibilityIdentifier("trash_explainer")
    }

    /// The bin's bottom chin, in `.safeAreaInset(edge: .bottom)` on the
    /// `ScrollView`. Owner's ask: a solid bar, so Empty Bin cannot end up
    /// over a bright photo behind it, and so this explainer is always on
    /// screen instead of scrolled away with the old `footerExplainer`.
    /// `TrashView.body` shows this only while the bin holds something.
    private var binChin: some View {
        VStack(spacing: 0) {
            Divider()
            VStack(spacing: 12) {
                // Path B: the tip stays until the bin was emptied. It has its own room, so it covers nothing.
                if startPath.showsEmptyBinTip, trashService.count > 0, !isEmptying {
                    StartTipBubble(tip: .emptyBin, arrow: .down)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, -6)   // the arrow sits right above the button
                }
                // At the limit or more, and not while the start tip of path B points at the button.
                if effectivePending >= BinTipRule.limitBytes, !isEmptying,
                   !(startPath.showsEmptyBinTip && trashService.count > 0) {
                    BinTipBubble(text: String(localized: "\(Fmt.bytes(effectivePending)) is ready to go",
                                              comment: "Bubble above Empty Bin when the bin is big. The size is for example '12 GB'."),
                                 arrow: .down, trailingEdge: false, arrowAtCenter: true, identifier: "bin_ready_bubble", isButton: false)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, -6)
                }
                emptyButton
                if library.authStatus == .limited, trashService.notSharedCount > 0 {
                    Text(BinNotSharedLine.text(count: trashService.notSharedCount))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .accessibilityIdentifier("trash_not_shared")
                }
                // At an accessibility Dynamic Type size the button alone
                // can already need the chin's full height; the explainer
                // moves into the scroll content below the grid instead
                // (`TrashView.body`), so it never gets cramped or clipped
                // here.
                if !dynamicTypeSize.isAccessibilitySize {
                    explainerText
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)
        }
        // `.bar` is a translucent blur Material — a bright cell behind it
        // bleeds through and its vibrancy tints the explainer text, which
        // is exactly what this chin exists to prevent. `systemBackground`
        // is opaque, and resolves dynamically to this sheet's own
        // elevated dark background (the sheet is presented, not the base
        // window, so iOS already resolves this color one shade lighter
        // than the app behind it), which is what makes the chin read as
        // the bottom half of the same sheet chrome instead of a floating
        // bar over the grid.
        .background(Color(uiColor: .systemBackground))
    }

    /// Calls `emptyBin()`, which calls PhotoKit's delete. This is the only
    /// point in this screen where the system confirmation dialog appears.
    /// A `nil` result means the user canceled the dialog, PhotoKit failed,
    /// or the queue is not safe to delete. In each case the queue does not
    /// change. An empty result means none of the queued ids still resolved
    /// in the library, so the delete frees nothing.
    private func performEmpty() async {
        var allowed = false
        Entitlements.shared.require(.emptyBin) { allowed = true }
        guard allowed else { return }
        isEmptying = true
        // New B: a person who leaves at the iOS question must not meet the price in the middle of the delete.
        startPath.binIsEmptying = true
        defer { startPath.binIsEmptying = false }
        Usage.shared.binEmptyAttempted()   // Counts each Empty Bin tap that goes through (a person with no plan never reaches it: the cover is up). Compare with `binEmptied` to find how many users cancel the system dialog.
        // Record the bytes for each id before the delete. Do not read
        // `trashService.pendingBytes` after it. PhotoKit skips an id that
        // no longer resolves. The freed-space message counts only deleted
        // ids.
        let entriesBeingFreed = trashService.entries
        let deletedIDs = await trashService.emptyBin(sizesFor: nextPlan)
        guard let deletedIDs, !deletedIDs.isEmpty else {
            isEmptying = false
            return
        }

        let freedEntries = entriesBeingFreed.filter { deletedIDs.contains($0.assetKey) }
        // Uses the same `max(bytes - replacementBytes, 0)` expression as
        // `TrashService.pendingBytes` and `reclaimedBytes`. This message
        // and the reclaimed pill then show the same figure.
        let freedBytes = freedEntries.reduce(Int64(0)) { $0 + max($1.bytes - $1.replacementBytes, 0) }
        freedBytesThisVisit += freedBytes
        let isEstimated = freedEntries.contains { $0.isEstimatedBytes }
        let firstOfPathB = AfterEmptyBin.save(freed: freedBytes, gone: trashService.lastEmptied, isEstimated: isEstimated,
                                              nextPlan: nextPlan, startPath: startPath)
        if firstOfPathB {
            // Path B, first Empty Bin: the "You cleared" screen shows, so no rating question on this visit.
            freedBytesThisVisit = 0
            // The sheet went away while iOS asked: nobody can see "You cleared", so the price comes now.
            if !startPath.binSheetIsUp { startPath.clearedClosed() }
        }
        isEmptying = false
        // Only while the bin sheet is up: with the sheet gone nobody sees the screen, so it is not made and not counted.
        if NextPlanMath.mayMakeScreen(freedBytes: freedBytes, firstOfPathB: firstOfPathB, binSheetIsUp: startPath.binSheetIsUp) {
            showCleared(bytes: freedBytes, isEstimated: isEstimated, firstOfPathB: firstOfPathB)
        }
        let freed = Fmt.bytes(freedBytes)
        // iOS keeps a deleted asset in Photos > Recently Deleted for 30
        // days. The storage becomes free after that. The message says
        // "will free up" so it matches what Settings > iPhone Storage
        // shows now.
        withAnimation {
            freedMessage = isEstimated
                ? String(localized: "About \(freed) will free up when Photos removes these items (within 30 days).")
                : String(localized: "\(freed) will free up when Photos removes these items (within 30 days).")
        }

        // The sheet stays open after Empty Bin finishes and shows the
        // freed message and the reclaimed counter. The Done button or a
        // swipe down closes the sheet.
    }

}

/// One grid cell: a thumbnail that opens a preview, plus its own small
/// restore glyph.
///
/// A tap on the cell opens a looping preview (`TrashPreviewView`), as in
/// the Recently Deleted screen in Photos. Only an explicit control removes
/// an item from the queue: the glyph here, or Restore inside the preview
/// sheet.
///
/// `trash_restore_<assetKey>` must stay on a directly tappable restore
/// control. `M2TrashTests.testTrashQueueRestoreEmpty` taps
/// `app.buttons["trash_restore_<id>"]` and checks that the button
/// disappears. The identifier lives on `restoreGlyph`.
private struct TrashCell: View {
    let entry: TrashEntry
    let trashService: TrashService
    /// Receives the result of each restore attempt from this cell.
    /// `TrashView` uses it to show or clear the failure banner.
    let onRestoreResult: (Bool) -> Void
    /// Called when the user taps the cell anywhere except the restore
    /// glyph.
    let onPreviewRequested: () -> Void

    @State private var thumbnail: UIImage?
    @State private var durationText = ""
    private let library = PhotoLibraryService.shared

    /// True when neither the stored key nor the cloud key names a live
    /// asset now. Reads `trashService.isLive(assetKey:)`. A row is dormant
    /// only after a liveness check confirms the asset is missing.
    /// `entry.dormantSince` only controls when the row leaves the queue.
    private var isDormant: Bool {
        !trashService.isLive(assetKey: entry.assetKey)
    }

    /// Duration applies only to a video. `PHAsset.duration` reads 0 for a
    /// photo, so the overlay and label skip duration entirely for a photo
    /// row instead of showing "0:00".
    private var isVideo: Bool { entry.mediaKind != TrashMediaKind.photo.rawValue }
    private var mediaNoun: String { isVideo ? String(localized: "Video") : String(localized: "Photo") }

    // One full sentence per case: word order and agreement differ by language.
    private var cellLabel: String {
        if isDormant {
            return isVideo ? String(localized: "Video, not available right now") : String(localized: "Photo, not available right now")
        }
        return isVideo ? String(localized: "Video, \(durationText)") : mediaNoun
    }

    private var previewHint: String {
        isVideo ? String(localized: "Opens a preview of this video") : String(localized: "Opens a preview of this photo")
    }

    private var restoreLabel: String {
        if isDormant {
            return isVideo ? String(localized: "Restore video, not available right now")
                           : String(localized: "Restore photo, not available right now")
        }
        return isVideo ? String(localized: "Restore video, \(durationText)") : String(localized: "Restore photo")
    }

    private var restoreHint: String {
        isVideo ? String(localized: "Removes this video from the trash queue")
                : String(localized: "Removes this photo from the trash queue")
    }

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let thumbnail, !isDormant {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.4)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 28)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomTrailing) {
                // A photo shows no duration badge, not even a dash, matching
                // Photos' Recently Deleted grid, which badges only videos.
                if isVideo {
                    Text(isDormant ? "\u{2014}" : durationText)
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.trailing, 5)
                        .padding(.bottom, 4)
                }
            }
            .overlay(alignment: .topTrailing) { restoreGlyph }
            // `replacementBytes` is the size of the 1080p copy that replaced
            // this original. It is zero for a row that did not come from a
            // shrink. A positive value marks a row whose original the user
            // did not choose to delete directly. The owner wants this badge
            // kept on every cell, even though `TrashView`'s "Shrunk" section
            // header and row already say the same thing for the section as
            // a whole.
            .overlay(alignment: .topLeading) {
                if entry.replacementBytes > 0 {
                    Text("Shrunk")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(.leading, 4)
                        .padding(.top, 4)
                        .accessibilityIdentifier("trash_shrunk_\(entry.assetKey)")
                        .accessibilityLabel("Shrunk: the original of a video Cloudfull replaced with a smaller copy")
                }
            }
            .overlay(alignment: .top) {
                if isDormant {
                    Text("Not available right now")
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(.top, 4)
                        .accessibilityIdentifier("trash_dormant_\(entry.assetKey)")
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                // A dormant asset does not resolve, so no preview can
                // load. The `.task` below skips the thumbnail and
                // duration fetch for the same reason.
                guard !isDormant else { return }
                onPreviewRequested()
            }
            .task {
                // A dormant row's stored key names nothing right now. Skip
                // the PhotoKit fetch instead of fetching a thumbnail or
                // duration that comes back empty.
                guard !isDormant else { return }
                thumbnail = await library.thumbnail(for: entry.assetKey, side: 200)
                if isVideo {
                    durationText = Fmt.duration(library.asset(for: entry.assetKey)?.duration ?? 0)
                }
            }
            // Uses `.accessibilityElement(children: .contain)` so
            // `trash_preview_` stays on the cell only. A bare identifier
            // on this group replaces child identifiers, which hides
            // `trash_restore_<assetKey>` on `restoreGlyph`.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("trash_preview_\(entry.assetKey)")
            // No ", shrunk original" suffix here. The restored `Shrunk`
            // badge above is its own accessibility element, with its own
            // longer label ("Shrunk: the original of a video Cloudfull
            // replaced with a smaller copy") — `.accessibilityElement(children:
            // .contain)` keeps it reachable as a separate stop, same as
            // `restoreGlyph`. Adding the suffix here too would make
            // VoiceOver say "shrunk" twice for the same cell.
            .accessibilityLabel(cellLabel)
            .accessibilityHint(isDormant ? "" : previewHint)
            // Do not add `.isButton` or a default `.accessibilityAction`
            // to this container. Either one makes the container a leaf
            // element. A leaf element hides `trash_restore_<assetKey>`,
            // and VoiceOver cannot reach Restore. A named action gives
            // the preview.
            .accessibilityAction(named: String(localized: "Preview")) {
                guard !isDormant else { return }
                onPreviewRequested()
            }
    }

    /// The one directly tappable restore control on this cell. It is a
    /// separate `Button` in an overlay. SwiftUI sends a tap in its frame
    /// to this button, not to the cell's `onTapGesture`.
    private var restoreGlyph: some View {
        Button {
            // Reads `replacementBytes` before the restore call, which
            // deletes the SwiftData row and can invalidate this object.
            let shrunkOriginal = entry.replacementBytes > 0
            let restored = trashService.restore(assetID: entry.assetKey)
            if restored { Usage.shared.binRestore(shrunkOriginal: shrunkOriginal) }
            withAnimation { onRestoreResult(restored) }
        } label: {
            Image(systemName: "arrow.uturn.backward.circle.fill")
                .font(.system(size: 18))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black.opacity(0.35))
                .padding(5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("trash_restore_\(entry.assetKey)")
        .accessibilityLabel(restoreLabel)
        .accessibilityHint(restoreHint)
    }
}

/// Preview of an item in the bin, as in the Recently Deleted screen in
/// Photos. A video loops and starts muted. A photo shows as a still
/// image. The only actions are Restore (the same `TrashService.restore`
/// that the cell glyph calls) and Close.
private struct TrashPreviewView: View {
    let assetKey: String
    @ObservedObject var trashService: TrashService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale

    private let library = PhotoLibraryService.shared
    @State private var player = AVPlayer()
    @State private var isMuted = true
    @State private var loadFailed = false
    @State private var endObserver: NSObjectProtocol?
    /// Holds the loaded image for a photo entry, since a photo has no
    /// player item.
    @State private var photo: UIImage?
    /// The preview container's own measured size, from `.onGeometryChange`
    /// on the `ZStack` below — never `UIScreen.main`. `.presentationDetents
    /// ([.large])` sizes this sheet to (approximately) the full screen on
    /// every display this runs on, Duo's inner and outer displays
    /// included, so this is the view-based equivalent of "the screen size"
    /// the old code reached for `UIScreen.main` to get.
    @State private var previewSize: CGSize = .zero

    private var isPhoto: Bool {
        trashService.entries.first { $0.assetKey == assetKey }?.mediaKind == TrashMediaKind.photo.rawValue
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if loadFailed {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(.white)
                        Text(isPhoto ? String(localized: "Couldn't load this photo") : String(localized: "Couldn't load this video"))
                            .font(.headline)
                            .foregroundStyle(.white)
                    }
                } else if isPhoto {
                    if let photo {
                        Image(uiImage: photo)
                            .resizable()
                            .scaledToFit()
                            .accessibilityIdentifier("preview_photo")
                    } else {
                        ProgressView().tint(.white)
                    }
                } else {
                    TrashPreviewPlayerView(player: player)
                }
            }
            // Measures this container instead of reading `UIScreen.main`,
            // which is deprecated and, on a multi-display device, is not
            // even necessarily the display this sheet is presented on.
            .onGeometryChange(for: CGSize.self) { $0.size } action: { _, newSize in
                previewSize = newSize
            }
            .navigationTitle("Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // A photo has no sound, so the toolbar has no mute item.
                // Do not hide the item instead, because a hidden item
                // draws an empty glass capsule.
                if !isPhoto {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            isMuted.toggle()
                            player.isMuted = isMuted
                        } label: {
                            Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        }
                        .accessibilityIdentifier("preview_mute_toggle")
                        .accessibilityLabel(isMuted ? String(localized: "Sound off") : String(localized: "Sound on"))
                        .accessibilityHint(isMuted ? String(localized: "Double tap to turn sound on") : String(localized: "Double tap to turn sound off"))
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button("Restore") {
                        // Reads `replacementBytes` before the restore call,
                        // which deletes the SwiftData row and can
                        // invalidate the matching entry.
                        let shrunkOriginal = (trashService.entries.first { $0.assetKey == assetKey }?.replacementBytes ?? 0) > 0
                        if trashService.restore(assetID: assetKey) { Usage.shared.binRestore(shrunkOriginal: shrunkOriginal) }
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .accentButtonLabel()
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("preview_restore")
                    .accessibilityLabel("Restore")
                    .accessibilityHint(isPhoto ? String(localized: "Removes this photo from the trash queue") : String(localized: "Removes this video from the trash queue"))

                    Button("Close") { dismiss() }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("preview_close")
                        .accessibilityLabel("Close")
                        .accessibilityHint("Closes this preview without changing the trash queue")
                }
                .padding()
                .background(.bar)
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        // Review fix: a photo preview used to load on the sheet's plain
        // `.task {}` below, which can run before `.onGeometryChange`
        // above ever fires — `previewSize` then reads `.zero`, and
        // `side` (its `max`) is 0, a request this view never meant to
        // make. Keyed on `previewSize` instead, so this task reruns
        // the moment the real size arrives (cancelling any zero-size
        // fetch already in flight), and skips outright while it is
        // still `.zero`. Split out from the video path below — that
        // one has no size dependency, and must not restart (a second
        // `playerItem` fetch, a second `NotificationCenter` observer
        // leaked alongside the first) every time geometry settles.
        .task(id: previewSize) {
            guard isPhoto, previewSize != .zero else { return }
            // Loads the photo at the preview container's own size
            // with aspect fit, never a guessed screen size. It uses
            // the same fetch as the bin thumbnails. The service does
            // the fetch off the main thread. `max(width, height)`
            // covers either orientation with one request, matching
            // `UIScreen.main.bounds.height`'s old intent of "the
            // long edge" without assuming which edge that is.
            let side = max(previewSize.width, previewSize.height) * displayScale
            let image = await library.thumbnail(for: assetKey, side: side, contentMode: .aspectFit)
            // Review fix: `withPhotoKitTimeout` also returns `nil` when
            // a new `previewSize` cancels this fetch, same as a real
            // failure. Bail out here instead of reporting that as
            // `loadFailed`.
            guard !Task.isCancelled else { return }
            guard let image else {
                loadFailed = true
                return
            }
            loadFailed = false
            photo = image
        }
        .task {
            guard !isPhoto else { return }
            guard let item = await library.playerItem(for: assetKey) else {
                loadFailed = true
                return
            }
            player.replaceCurrentItem(with: item)
            player.isMuted = isMuted
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    player.seek(to: .zero)
                    player.play()
                }
            }
            player.play()
        }
        .onDisappear {
            player.pause()
            if let endObserver {
                NotificationCenter.default.removeObserver(endObserver)
            }
        }
    }
}

/// An `AVPlayerLayer` view for `TrashPreviewView`. It shows aspect-fit
/// video on black with no AVKit controls, like `PlayerPageView`. It does
/// not reuse the private player view in `PlayerPageView`, because this
/// preview needs no scrubbing, preloading, or fullscreen.
private struct TrashPreviewPlayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> TrashPreviewPlayerContainerView {
        let view = TrashPreviewPlayerContainerView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: TrashPreviewPlayerContainerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }
}

private final class TrashPreviewPlayerContainerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        // swiftlint:disable:next force_cast
        layer as! AVPlayerLayer
    }
}


// MARK: - Shared Bin parts

/// The Limited-access line in the Bin (1.3.8): rows whose asset is not shared stay in the bin.
enum BinNotSharedLine {
    nonisolated static func text(count: Int) -> String {
        // One catalog key with plural variants (one / other) in every language.
        String(localized: "\(count) items are not shared and stay in the bin.")
    }
}

/// The Bin's count line: "x videos · y photos · <bytes>". Shared by
/// `TrashView` and the onboarding walk-through.
enum BinCountLine {
    /// Leaves out a kind with a zero count. Adds "About " before the
    /// bytes when the size is an estimate. Uses singular or plural.
    static func text(videoCount: Int, photoCount: Int, bytes: Int64, estimated: Bool) -> String {
        let plainSize = Fmt.bytes(bytes)
        let size = estimated ? String(localized: "About \(plainSize)") : plainSize
        var kindParts: [String] = []
        if videoCount > 0 {
            kindParts.append(String(localized: "\(videoCount) videos"))
        }
        if photoCount > 0 {
            kindParts.append(String(localized: "\(photoCount) photos"))
        }
        let kinds = kindParts.joined(separator: " \u{00B7} ")
        return "\(kinds) \u{00B7} \(size)"
    }
}

/// A small, plain title above a section's grid, in the same voice as a
/// system `List` section header.
struct BinSectionHeader: View {
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 6)
            // Lets VoiceOver announce this as a header and jump between
            // sections with the rotor.
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// The "Empty Bin" button look: red text on a large glass capsule.
    /// `role: .destructive` alone does not render red on `.glass`, so the
    /// tint is explicit.
    func emptyBinButtonChrome() -> some View {
        buttonStyle(.glass).tint(.red).controlSize(.large)
    }
}
