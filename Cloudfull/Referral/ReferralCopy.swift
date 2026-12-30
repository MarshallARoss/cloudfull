//
//  ReferralCopy.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import StoreKit

/// Every line of "Give a month, get a month", in one place. The groups are the screens, and the numbers are the
/// screen numbers of the design. Every line is owner copy: the English text is the catalog key in
/// `Localizable.xcstrings`, and a changed word needs a new catalog entry.
///
/// The lock screen messages (28, 32, 34, 45) are not here. The server names them by the `push.*` keys.
///
/// The lines with a number have no plural forms. "One" has its own line, and the line with `%lld` is for 2 or more.
enum ReferralCopy {

    // MARK: - Used on several screens

    /// The main button of 23, 39, 41 and 41b.
    static var keepGoing: String { StreakCopy.keepGoing }

    /// The gift row (8, 9, 23, 29, 31, 35, 38, 40, 41). `earns` is false for Lifetime, $6.99 and family people
    /// (`ReferralRules.earns`): they get no month, so the row names only the friend's month.
    static func giftRow(earns: Bool) -> String {
        earns
            ? String(localized: "Give a month, get a month", comment: "Row text. Must fit ONE line in the Settings row at 375 pt. Place (design screen numbers): gift row 8,9,23,29,31,35,38,40,41.")
            : String(localized: "Give a friend 1 month free", comment: "Gift row for people who earn no month. One line. Place (design screen numbers): row 8,9,23 for Lifetime, $6.99, family.")
    }

    // MARK: - Price screen (1, 4, 6, 15, 19)

    enum Price {
        /// The left small card (1, 4, 6). Its button is `messageMe`.
        static var questionsCard: String { String(localized: "Questions about\nCloudfull or pricing?", comment: "Price screen, left small card. Two forced lines. The button under it is the existing key \"Message me\". Place (design screen numbers): paywall 1,4,6 (left card).") }
        static var messageMe: String { PaywallCopy.messageSheetTitle }
        /// The right small card (1, 4, 6). Its button is `enterCode`.
        static var codeCard: String { String(localized: "Got a link or code?\nUse it here.", comment: "Price screen, right small card. Two forced lines. Place (design screen numbers): paywall 1,4,6 (right card).") }
        static var enterCode: String { String(localized: "Enter code", comment: "Button that opens the code box. The same words must be quoted in web.body. Place (design screen numbers): paywall card button; web page quotes it.") }

        /// 19: the right card after a friend's code, and its check mark line.
        static var codeReadyCard: String { String(localized: "Your free month\nis ready to use.", comment: "Price screen after a friend code was added. Two forced lines. Place (design screen numbers): paywall 19 (right card).") }
        static var codeAdded: String { String(localized: "Code added", comment: "Check mark line on the right card. Place (design screen numbers): paywall 19 (right card check).") }

        /// The main button of 15 and 19.
        static var startFreeMonth: String { String(localized: "Start my free month", comment: "Main button of the price screen when a free month waits. Place (design screen numbers): paywall 15, 19 (main button).") }

        /// 15: the right card of a person whose plan ended. `months` is the length of the next confirm.
        static func friendPaidCard(friends: Int, months: Int) -> String {
            if months >= 2 {
                // Each month comes from one friend who paid, so there are never fewer friends than months.
                // There is no line for "1 friend, 2 months".
                let friends = max(friends, months)
                return String(localized: "\(friends) friends paid!\nYour \(months) months are free.", comment: "First number = friends who paid, second = free months of the next confirm. Two forced lines. Place (design screen numbers): paywall 15, 2 or more months (N7).")
            }
            if friends >= 2 {
                return String(localized: "\(friends) friends paid!\nYour month is free.", comment: "%lld = friends who paid (2 or more). Only one month in the next confirm. Two forced lines. Place (design screen numbers): paywall 15, 2 or more friends, 1 month in this confirm (spec 16).")
            }
            return String(localized: "A friend paid!\nYour month is free.", comment: "Price screen of a person whose plan ended, one friend paid. Two forced lines. Place (design screen numbers): paywall 15 (right card).")
        }

        /// 15: the check mark line under the card.
        static func addedCheck(months: Int) -> String {
            months >= 2
                ? String(localized: "Months added", comment: "Check mark line, more months (N7). Place (design screen numbers): paywall 15 (right card check), 2 or more months.")
                : String(localized: "Month added", comment: "Check mark line, one month. Place (design screen numbers): paywall 15 (right card check).")
        }

        /// The price line of 15 and 19: "1 month free then $1 / month". `price` is the monthly price from StoreKit.
        static func priceLine(freeMonths: Int, price: String) -> String {
            PaywallCopy.trialPriceLine(trial: PaywallCopy.trialPrimary(value: freeMonths, unit: .month), price: price)
        }
    }

    // MARK: - Gift screen (3, 7) and share screens (10, 12, 13, 33, 37, 42)

    enum Share {
        /// 3, 7, 10, 33, 37, 42.
        static var title: String { String(localized: "Give a month,\nget a month", comment: "Big title, two forced lines. Place (design screen numbers): 3,7,10,33,37,42 (title).") }
        static var body: String { String(localized: "Your friend gets 1 month free.\nWhen they pay, you get 1 month free too.", comment: "Two forced lines. Place (design screen numbers): 3,7,10,33,37,42 (body).") }
        /// The white button of 3, 7, 10, 33, 37, 42.
        static var skipFreeMoney: String { String(localized: "Skip free money", comment: "Skip button. The owner dictated \"free money\": do not soften. Place (design screen numbers): gift and share screens (white button).") }
        /// The main button of every gift and share screen.
        static var shareMyLink: String { String(localized: "Share my link", comment: "Main button. Opens the share sheet. Place (design screen numbers): gift and share screens (main button).") }

        /// 12, 13.
        static var ownerTitle: String { String(localized: "Give a friend\n1 month free", comment: "Title for Lifetime, $6.99 and family people. Two forced lines. Place (design screen numbers): 12,13 (title).") }
        /// 12: Lifetime and $6.99.
        static var ownerBody: String { String(localized: "You own Cloudfull for life. Thanks!", comment: "Lifetime and $6.99 owners. Place (design screen numbers): 12 (body).") }
        /// 13: Family Sharing.
        static var familyBody: String { String(localized: "Your family shares Cloudfull with you.", comment: "Family Sharing member. Place (design screen numbers): 13 (body).") }
        /// The white button of 12 and 13.
        static var skip: String { String(localized: "Skip") }

        static func title(for variant: ReferralShareVariant) -> String {
            variant == .monthly ? title : ownerTitle
        }

        static func body(for variant: ReferralShareVariant) -> String {
            switch variant {
            case .monthly: return body
            case .owner: return ownerBody
            case .family: return familyBody
            }
        }

        static func skipButton(for variant: ReferralShareVariant) -> String {
            variant == .monthly ? skipFreeMoney : skip
        }

        /// The counts card (10, 12, 13, 33, 37, 42): the label left of each number.
        static var friendsJoined: String { String(localized: "Friends who joined", comment: "Label left of a number. Place (design screen numbers): counts card 10,33,37,42,12,13.") }
        static var friendsPaid: String { String(localized: "Friends who paid", comment: "Label left of a number. Place (design screen numbers): counts card.") }
        static var freeMonthsTotal: String { String(localized: "Free months total", comment: "Label left of a number. Earned months. Place (design screen numbers): counts card.") }

        /// The message in the share sheet (11, 16). The link follows it.
        static var message: String { String(localized: "I love Cloudfull and think you will too! It's a fun and heartwarming way to save on iCloud storage and relive memories with my friends", comment: "The message a friend gets. The link follows it. No period at the end. Owner words. Place (design screen numbers): share sheet 11,16.") }
    }

    // MARK: - Settings, section "Friends" (8, 9, 14, 31, 38, 44)

    enum Friends {
        static var header: String { String(localized: "Friends", comment: "Settings section header. Place (design screen numbers): Settings section header 8,14,31,38,44.") }
        /// 14, 38: opens the code box.
        static var codeRow: String { String(localized: "Got a link or code?", comment: "Settings row that opens the code box. Place (design screen numbers): Settings row 14,38; row of the code box.") }

        /// 31: the check row. `months` is the length of the next confirm.
        static func readyRow(months: Int) -> String {
            months >= 2
                ? String(localized: "Your \(months) free months are ready", comment: "%lld = months of the next confirm. Place (design screen numbers): Settings row 31, more months (N6).")
                : String(localized: "Your free month is ready", comment: "Check row, one month waits. Place (design screen numbers): Settings row 31.")
        }

        /// 44: the switch.
        static var tellMe: String { String(localized: "Tell me when a friend joins", comment: "Switch label. Place (design screen numbers): Settings switch 44.") }
        /// Under the switch while iOS does not allow messages.
        static var notificationsOff: String { String(localized: "Turn on notifications in iOS Settings") }
    }

    // MARK: - Code box (21, 24, 25, 26, 27)

    enum CodeBox {
        static var title: String { String(localized: "Add your link or code", comment: "Title of the code box. Place (design screen numbers): code sheet 21 (title).") }
        static var placeholder: String { String(localized: "Link or code", comment: "Placeholder of the text field. Paste is Apple’s own button. Place (design screen numbers): code sheet 21 (field placeholder).") }
        static var add: String { String(localized: "Add", comment: "Main button of the code box. Place (design screen numbers): code sheet 21 (main button).") }
        /// 24.
        static var notFound: String { String(localized: "We can’t find this code. Check it and try again.", comment: "Error under the field. The curly apostrophe is part of the English. Place (design screen numbers): code sheet 24.") }
        /// 25.
        static var ownCode: String { String(localized: "This is your own code. Send it to a friend.", comment: "Error under the field. Place (design screen numbers): code sheet 25.") }
        /// 26.
        static var newPeopleOnly: String { String(localized: "This code is for new people only.", comment: "Error under the field. Place (design screen numbers): code sheet 26.") }
        /// 27, and the alerts with no connection.
        static var offline: String { String(localized: "No internet. Try again when you are online.", comment: "No network. Place (design screen numbers): code sheet 27 and alerts.") }
        /// N8: our server has a problem. The code box and the alerts.
        static var serverProblem: String { String(localized: "That did not work. Try again in a minute.", comment: "Our server has a problem. Place (design screen numbers): code sheet and alerts (N8).") }
        /// N9: the free week with auto-renew off.
        static var readyAfterFreeWeek: String { String(localized: "Your free month is ready when your free week ends.", comment: "Free week with auto-renew off. Place (design screen numbers): code sheet (N9).") }

        /// The line under the field after a check. Nil when the box shows no line. A text with no code in it
        /// gets the words of 24.
        static func message(for result: ReferralCodeResult) -> String? {
            switch result {
            case .badCode, .noCode: return notFound
            case .ownCode: return ownCode
            case .hadPlan: return newPeopleOnly
            case .offline: return offline
            case .busy: return serverProblem
            case .savedForLater: return readyAfterFreeWeek
            case .added, .kept: return nil
            }
        }
    }

    // MARK: - "You already have Cloudfull" (23)

    enum AlreadyHave {
        static var title: String { String(localized: "You already\nhave Cloudfull", comment: "Title, two forced lines. Place (design screen numbers): 23 (title).") }
        static var body: String { String(localized: "This gift is for new people.\nYou can give one too.", comment: "Two forced lines. Place (design screen numbers): 23 (body).") }
    }

    // MARK: - A friend paid (29, 35, 40, 41, 41b)

    enum Reward {
        /// The title of all of them. `friends` are the friends who paid.
        static func title(friends: Int) -> String {
            friends >= 2
                ? String(localized: "\(friends) friends paid!", comment: "Title, %lld = friends who paid (2 or more). Place (design screen numbers): 35,N2,N3 (title).")
                : String(localized: "A friend paid!", comment: "Title, one friend paid. Place (design screen numbers): 29,40,41 and N1 (title).")
        }

        /// 29, 35, 40. `months` is the length of this confirm.
        static func readyBody(months: Int) -> String {
            months >= 2
                ? String(localized: "Your next \(months) months are free.", comment: "%lld = free months of this confirm (2 or more). Place (design screen numbers): 35 (body).")
                : String(localized: "Your next month is free.", comment: "Body, one free month ready. Place (design screen numbers): 29,40 (body); also 35 when only 1 month is in this confirm.")
        }

        /// 41 (and N3): a free month runs. `months` counts all months that wait.
        static func waitsFreeBody(months: Int) -> String {
            months >= 2
                ? String(localized: "You get \(months) more free months.\nThey come after this free month.", comment: "%lld = all months that wait. Two forced lines. Place (design screen numbers): 41, more friends (N3).")
                : String(localized: "You get one more free month.\nIt comes after this free month.", comment: "A free month runs now. Two forced lines. Place (design screen numbers): 41 (body).")
        }

        /// 41b (N1, N2): the person has not paid yet. `months` counts all months that wait.
        static func waitsFirstBody(months: Int) -> String {
            months >= 2
                ? String(localized: "You get \(months) free months.\nThey come after your first paid month.", comment: "%lld = all months that wait. Two forced lines. Place (design screen numbers): 41b, more friends (N2).")
                : String(localized: "You get one free month.\nIt comes after your first paid month.", comment: "Sharer has not paid yet. Two forced lines. Place (design screen numbers): 41b, one friend (N1).")
        }

        /// The main button of 29, 35, 40.
        static var confirmWithApple: String { String(localized: "Confirm with Apple", comment: "Opens Apple’s sheet. Place (design screen numbers): 29,35,40 (main button).") }

        static func title(for card: ReferralRewardCard) -> String {
            switch card {
            case .ready(let friends, _), .waitsFree(let friends, _), .waitsFirstPayment(let friends, _):
                return title(friends: friends)
            }
        }

        static func body(for card: ReferralRewardCard) -> String {
            switch card {
            case .ready(_, let months): return readyBody(months: months)
            case .waitsFree(_, let months): return waitsFreeBody(months: months)
            case .waitsFirstPayment(_, let months): return waitsFirstBody(months: months)
            }
        }
    }

    // MARK: - The free week, month added (39)

    enum Added {
        static var title: String { String(localized: "Your free month\nis added", comment: "Title, two forced lines. Place (design screen numbers): 39 (title).") }
        /// `price` is the monthly price from StoreKit.
        static func body(price: String) -> String {
            String(localized: "It starts after your free week.\nThen it is \(price) a month.", comment: "%@ = the monthly price from StoreKit ($1). Two forced lines. Place (design screen numbers): 39 (body).")
        }
    }

    // MARK: - The question about messages (43)

    enum PushAsk {
        static var title: String { String(localized: "Know when\na friend joins?", comment: "Two forced lines. Place (design screen numbers): 43 (title).") }
        static var body: String { String(localized: "We send you a message when\na friend joins, and when they pay.", comment: "Two forced lines. Place (design screen numbers): 43 (body).") }
        /// Lifetime, $6.99 and family people earn nothing and get no message when a friend pays.
        static var joinedOnlyBody: String { String(localized: "We send you a message when\na friend joins.", comment: "Two forced lines. The body for people who earn no month: the full line without its end. Place (design screen numbers): 43 (body), Lifetime, $6.99, family.") }
        static func body(earns: Bool) -> String { earns ? body : joinedOnlyBody }
        static var noThanks: String { String(localized: "No thanks", comment: "Declines messages. Place (design screen numbers): 43 (white button).") }
        static var yesTellMe: String { String(localized: "Yes, tell me", comment: "Agrees to messages. Place (design screen numbers): 43 (main button).") }
    }

    // MARK: - The alert "Delete your link?" (N11)

    enum DeleteLink {
        static var title: String { String(localized: "Delete your link?", comment: "Alert title, opened by get.cloudfull.app/delete. Place (design screen numbers): delete alert (N11 title).") }
        static var message: String { String(localized: "Your link stops working, and free months that wait go away.", comment: "Alert message. Buttons are the existing keys \"Delete\" and \"Cancel\". Place (design screen numbers): delete alert (N11 message).") }
        static var delete: String { String(localized: "Delete") }
        static var cancel: String { String(localized: "Cancel") }
    }
}
