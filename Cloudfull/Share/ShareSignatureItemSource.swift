//
//  ShareSignatureItemSource.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import AVFoundation
import LinkPresentation
import UIKit
import UniformTypeIdentifiers

/// The "sent from cloudfull.app" line on the share sheet. The share sheet
/// asks each item source for its item after the person picks a target. So
/// this source hands the line to Messages, Mail, and WhatsApp only. Every
/// other target gets the file alone. An extra text item would add a `.txt`
/// file to AirDrop, Save, and Files. It would replace the image on the
/// clipboard for Copy. It could break Add to Album and other apps that
/// Cloudfull has not tested.
///
/// This follows the pattern of `LivePhotoBundleItemSource`.
final class ShareSignatureItemSource: NSObject, UIActivityItemSource {
    static let text = "sent from cloudfull.app ☁️"

    /// The only targets that get the line.
    static let activityTypes: Set<UIActivity.ActivityType> = [
        .message,
        .mail,
        UIActivity.ActivityType("net.whatsapp.WhatsApp.ShareExtension"),
    ]

    private let placeholder: URL

    /// `placeholder` is the shared file's URL. The placeholder mirrors the
    /// file, not the text, so share extensions that take no text (TikTok)
    /// still appear. This is a device-tested experiment.
    init(placeholder: URL) {
        self.placeholder = placeholder
    }

    /// Sizes and types the share sheet's first check, before any target is
    /// chosen. It is the file's URL, so the sheet sees no text attachment.
    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        placeholder
    }

    /// Plain text for the signature targets. The file's own type for every
    /// other target.
    func activityViewController(
        _ activityViewController: UIActivityViewController,
        dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?
    ) -> String {
        if let activityType, Self.activityTypes.contains(activityType) {
            return UTType.plainText.identifier
        }
        return UTType(filenameExtension: placeholder.pathExtension)?.identifier ?? UTType.data.identifier
    }

    /// The line for Messages, Mail, and WhatsApp. `nil` for every other
    /// target, including a nil `activityType`, so the share sheet leaves
    /// this item out.
    func activityViewController(
        _ activityViewController: UIActivityViewController,
        itemForActivityType activityType: UIActivity.ActivityType?
    ) -> Any? {
        guard let activityType, Self.activityTypes.contains(activityType) else { return nil }
        return Self.text
    }
}

/// The shared file as its own item source. It gives the share sheet header
/// its own metadata, so the header reads "Photo" or "Video" and not
/// "2 documents" when the signature source mirrors the file as its
/// placeholder.
final class SharedFileItemSource: NSObject, UIActivityItemSource {
    private let url: URL

    init(url: URL) {
        self.url = url
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        url
    }

    /// The file for every target.
    func activityViewController(
        _ activityViewController: UIActivityViewController,
        itemForActivityType activityType: UIActivity.ActivityType?
    ) -> Any? {
        url
    }

    /// The file's own type for every target.
    func activityViewController(
        _ activityViewController: UIActivityViewController,
        dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?
    ) -> String {
        Self.type(for: url)?.identifier ?? UTType.data.identifier
    }

    /// The header's title and preview. The title is "Video" or "Photo". A
    /// photo previews as itself. A video previews as a thumbnail of its
    /// first frame, made by `AVAssetImageGenerator` when the share sheet asks.
    /// The header does not show a `videoProvider` preview.
    func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.originalURL = url
        metadata.url = url
        if Self.isVideo(url) {
            metadata.title = "Video"
            metadata.imageProvider = Self.thumbnailProvider(for: url)
        } else {
            metadata.title = "Photo"
            metadata.imageProvider = NSItemProvider(contentsOf: url)
        }
        return metadata
    }

    /// An item provider that makes the first-frame thumbnail of the video
    /// at `url` when it is loaded.
    static func thumbnailProvider(for url: URL) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerObject(ofClass: UIImage.self, visibility: .all) { completion in
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 600, height: 600)
            generator.generateCGImageAsynchronously(for: .zero) { cgImage, _, _ in
                withExtendedLifetime(generator) {}
                completion(cgImage.map(UIImage.init(cgImage:)), nil)
            }
            return nil
        }
        return provider
    }

    static func type(for url: URL) -> UTType? {
        UTType(filenameExtension: url.pathExtension)
    }

    static func isVideo(_ url: URL) -> Bool {
        guard let type = type(for: url) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .audiovisualContent)
    }
}
