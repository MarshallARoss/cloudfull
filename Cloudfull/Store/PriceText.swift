//
//  PriceText.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import StoreKit

/// How a plan price reads on screen (1.3.5): a whole amount has no decimals ("$1", "$10"), any other keeps them
/// ("$2.99", "$9.99"). The currency symbol and its place come from the product's own format style (its locale), never
/// from a hard-coded "$". Text only: analytics and the ad checkout value read the numeric `product.price`.
enum PriceText {
    static func format(_ price: Decimal, style: Decimal.FormatStyle.Currency) -> String {
        var whole = price
        var rounded = Decimal()
        NSDecimalRound(&rounded, &whole, 0, .plain)
        let isWhole = rounded == price
        return price.formatted(isWhole ? style.precision(.fractionLength(0)) : style)
    }

    /// Every amount of the savings path and the one-time price screen (1.3.15): the digits and the symbol of the
    /// offered product's own style, with no thousands separator ("$1200", owner 2026-12-30). With `digits` nil a
    /// product price reads as its `displayPrice`. Apple's year and the saving pass the decimals of the price row.
    static func offer(_ amount: Decimal, style: Decimal.FormatStyle.Currency, digits: Int? = nil) -> String {
        var plain = style.grouping(.never)
        if let digits { plain = plain.precision(.fractionLength(digits)) }
        return amount.formatted(plain)
    }
}

extension Product {
    /// The price for display: "$1", "$10", "$2.99". The one helper every plan price text uses.
    var priceText: String { PriceText.format(price, style: priceFormatStyle) }
}
