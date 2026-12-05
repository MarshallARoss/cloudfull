//
//  ShareSignatureItemSourceTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Cloudfull

@Suite("ShareSignatureItemSourceTests")
struct ShareSignatureItemSourceTests {

    private let fileURL = URL(fileURLWithPath: "/tmp/a.jpg")
    private let whatsApp = UIActivity.ActivityType("net.whatsapp.WhatsApp.ShareExtension")

    @MainActor
    private func item(for type: UIActivity.ActivityType?) -> Any? {
        let controller = UIActivityViewController(activityItems: [], applicationActivities: nil)
        return ShareSignatureItemSource(placeholder: fileURL).activityViewController(controller, itemForActivityType: type)
    }

    @MainActor
    @Test("Messages, Mail, and WhatsApp get the signature line")
    func signatureTargets() {
        for type in [UIActivity.ActivityType.message, .mail, whatsApp] {
            #expect(item(for: type) as? String == ShareSignatureItemSource.text, "\(type.rawValue)")
        }
    }

    @MainActor
    @Test("Every other target and a nil type get no item")
    func otherTargets() {
        let others: [UIActivity.ActivityType] = [
            .airDrop, .copyToPasteboard, .saveToCameraRoll, AddToAlbumActivity.activityType,
        ]
        for type in others {
            #expect(item(for: type) == nil, "\(type.rawValue)")
        }
        #expect(item(for: nil) == nil)
    }

    @MainActor
    @Test("The placeholder is the file URL")
    func placeholder() {
        let controller = UIActivityViewController(activityItems: [], applicationActivities: nil)
        let value = ShareSignatureItemSource(placeholder: fileURL).activityViewControllerPlaceholderItem(controller)
        #expect(value as? URL == fileURL)
    }

    @MainActor
    @Test("PresentedShare items end with the signature source")
    func presentedShareItems() {
        let share = ShareCoordinator.PresentedShare(
            assetID: "a", url: URL(fileURLWithPath: "/tmp/a.jpg"),
            isTemporaryCopy: false, additionalURLs: [], activityItemsOverride: nil)
        #expect(share.activityItems.count == 2)
        #expect(share.activityItems.last is ShareSignatureItemSource)
    }

    @MainActor
    @Test("A Live pick (override items) gets exactly its items and no signature")
    func livePickHasNoSignature() {
        let share = ShareCoordinator.PresentedShare(
            assetID: "a", url: URL(fileURLWithPath: "/tmp/a.jpg"),
            isTemporaryCopy: false, additionalURLs: [], activityItemsOverride: ["x"])
        #expect(share.activityItems.count == 1)
        #expect(share.activityItems.first as? String == "x")
        #expect(!share.activityItems.contains { $0 is ShareSignatureItemSource })
    }

    @MainActor
    @Test("Data type is plain text for signature targets and the file type otherwise")
    func dataTypes() {
        let controller = UIActivityViewController(activityItems: [], applicationActivities: nil)
        let source = ShareSignatureItemSource(placeholder: fileURL)
        for type in [UIActivity.ActivityType.message, .mail, whatsApp] {
            #expect(source.activityViewController(controller, dataTypeIdentifierForActivityType: type) == UTType.plainText.identifier)
        }
        #expect(source.activityViewController(controller, dataTypeIdentifierForActivityType: .airDrop) == UTType.jpeg.identifier)
        #expect(source.activityViewController(controller, dataTypeIdentifierForActivityType: nil) == UTType.jpeg.identifier)
    }
}
