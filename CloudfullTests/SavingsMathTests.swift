//
//  SavingsMathTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

struct SavingsUsdCase: Sendable, CustomTestStringConvertible {
    let gigabytes: Double
    let library: Int
    let fits: ICloudTier
    let smaller: ICloudTier
    let delete: Int
    let cost: [Int]    // 1, 5, 10 years
    let save: [Int]
    var testDescription: String { "\(gigabytes) GB" }
}

let savingsUsdCases: [SavingsUsdCase] = [
    SavingsUsdCase(gigabytes: 53, library: 55, fits: .gb200, smaller: .gb50, delete: 5, cost: [36, 180, 360], save: [24, 120, 240]),
    SavingsUsdCase(gigabytes: 87, library: 85, fits: .gb200, smaller: .gb50, delete: 40, cost: [36, 180, 360], save: [24, 120, 240]),
    SavingsUsdCase(gigabytes: 150, library: 150, fits: .gb200, smaller: .gb50, delete: 110, cost: [36, 180, 360], save: [24, 120, 240]),
    SavingsUsdCase(gigabytes: 200, library: 200, fits: .gb200, smaller: .gb50, delete: 165, cost: [36, 180, 360], save: [24, 120, 240]),
    SavingsUsdCase(gigabytes: 208, library: 210, fits: .tb2, smaller: .gb200, delete: 10, cost: [120, 600, 1_200], save: [84, 420, 840]),
    SavingsUsdCase(gigabytes: 310, library: 310, fits: .tb2, smaller: .gb200, delete: 120, cost: [120, 600, 1_200], save: [84, 420, 840]),
    SavingsUsdCase(gigabytes: 2_450, library: 2_450, fits: .tb6, smaller: .tb2, delete: 435, cost: [360, 1_800, 3_600], save: [240, 1_200, 2_400]),
    SavingsUsdCase(gigabytes: 6_050, library: 6_050, fits: .tb6, smaller: .tb2, delete: 4_300, cost: [360, 1_800, 3_600], save: [240, 1_200, 2_400]),
    SavingsUsdCase(gigabytes: 6_150, library: 6_150, fits: .tb12, smaller: .tb6, delete: 10, cost: [720, 3_600, 7_200], save: [360, 1_800, 3_600]),
    SavingsUsdCase(gigabytes: 12_000, library: 12_000, fits: .tb12, smaller: .tb6, delete: 6_290, cost: [720, 3_600, 7_200], save: [360, 1_800, 3_600]),
]

/// The money math of the numbers screen (1.3.12): the shown library size, the tier, the delete amount, the rounded
/// yearly prices and the formatting. Pure code: no photo library, no StoreKit.
@Suite("SavingsMath")
struct SavingsMathTests {
    // MARK: Helpers

    private func price(_ text: String) -> Decimal {
        Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) ?? -1
    }

    /// A price entry from strings, the way the table holds them.
    private func entry(_ currency: String, _ monthly: [ICloudTier: String]) -> ICloudPriceEntry {
        ICloudPriceEntry(currency: currency, monthly: monthly.mapValues { price($0) })
    }

    private var us: ICloudPriceEntry {
        entry("USD", [.gb50: "0.99", .gb200: "2.99", .tb2: "9.99", .tb6: "29.99", .tb12: "59.99"])
    }

    /// iCloud GB (binary) as bytes: the unit of the numbers screen.
    private func gib(_ gigabytes: Double) -> Int64 { Int64(gigabytes * Double(ICloudTier.bytesPerGB)) }

    private func estimate(_ gigabytes: Double) -> LibraryEstimate {
        LibraryEstimate(photos: 44_801, videos: 3_412, bytes: gib(gigabytes))
    }

    private func offer(_ gigabytes: Double, _ prices: ICloudPriceEntry, key: String = "USA") throws -> SavingsOffer {
        try SavingsMath.offer(estimate: estimate(gigabytes), prices: prices, pricesKey: key).get()
    }

    private func table(_ code: String) throws -> (entry: ICloudPriceEntry, key: String) {
        let found = ICloudPriceTable.shared.entry(forStorefront: code)
        try #require(found.key == code, "\(code) must be in the bundled table")
        return found
    }

    // MARK: shownGB, deleteGB, digits, yearly

    @Test("shownGB: 5 GB steps under 100 GB, 10 GB steps from 100 GB, ties round up")
    func shownGB() {
        #expect(SavingsMath.shownGB(bytes: 0) == 0)
        #expect(SavingsMath.shownGB(bytes: -5) == 0)
        #expect(SavingsMath.shownGB(bytes: gib(4)) == 5)
        #expect(SavingsMath.shownGB(bytes: gib(86.9)) == 85)
        #expect(SavingsMath.shownGB(bytes: gib(87.6)) == 90)
        #expect(SavingsMath.shownGB(bytes: gib(312.4)) == 310)
        // The edges.
        #expect(SavingsMath.shownGB(bytes: gib(97.49)) == 95)
        #expect(SavingsMath.shownGB(bytes: gib(97.5)) == 100)
        #expect(SavingsMath.shownGB(bytes: gib(97.6)) == 100)
        #expect(SavingsMath.shownGB(bytes: gib(104.99)) == 100)
        #expect(SavingsMath.shownGB(bytes: gib(105)) == 110)
        #expect(SavingsMath.shownGB(bytes: gib(52.4)) == 50)
        #expect(SavingsMath.shownGB(bytes: gib(52.5)) == 55)
    }

    @Test("deleteGB: the exact bytes over the plan, in file GB (decimal), up to the next 5; nothing over is 0")
    func deleteGB() {
        #expect(SavingsMath.deleteGB(excess: -1) == 0)
        #expect(SavingsMath.deleteGB(excess: 0) == 0)
        #expect(SavingsMath.deleteGB(excess: 1) == 5)
        #expect(SavingsMath.deleteGB(excess: 5_000_000_000) == 5, "clearing exactly the excess fits")
        #expect(SavingsMath.deleteGB(excess: 5_000_000_001) == 10)
        #expect(SavingsMath.deleteGB(excess: ICloudTier.bytesPerGB) == 5, "51 iCloud GB over the 50 GB plan")
        #expect(SavingsMath.deleteGB(excess: 100 * ICloudTier.bytesPerGB) == 110)
    }

    @Test("digits: 0 for most currencies, 2 for small unit prices, 0 always for JPY and KRW")
    func digits() {
        #expect(SavingsMath.digits(for: us) == 0)
        #expect(SavingsMath.digits(for: entry("USD", [.gb50: "0.25"])) == 2)
        #expect(SavingsMath.digits(for: entry("JPY", [.gb50: "0.25"])) == 0)
        #expect(SavingsMath.digits(for: entry("KRW", [.gb50: "0.25"])) == 0)
        #expect(SavingsMath.digits(for: entry("USD", [:])) == 0)
    }

    @Test("digits: exactly 10 units a year uses 0, just under uses 2")
    func digitsBoundary() {
        // 12 x 0.84 = 10.08, 12 x 0.83 = 9.96.
        #expect(SavingsMath.digits(for: entry("XXX", [.gb50: "0.84"])) == 0)
        #expect(SavingsMath.digits(for: entry("XXX", [.gb50: "0.83"])) == 2)
    }

    @Test("yearly: 12 x monthly, rounded half up to the digits; free is 0")
    func yearly() {
        #expect(SavingsMath.yearly(.gb50, in: us, digits: 0) == 12)       // 11.88
        #expect(SavingsMath.yearly(.gb200, in: us, digits: 0) == 36)      // 35.88
        #expect(SavingsMath.yearly(.tb2, in: us, digits: 0) == 120)       // 119.88
        #expect(SavingsMath.yearly(.free, in: us, digits: 0) == 0)
        #expect(SavingsMath.yearly(.gb50, in: us, digits: 2) == price("11.88"))
        // Half up: 12 x 0.375 = 4.5 rounds to 5.
        #expect(SavingsMath.yearly(.gb50, in: entry("XXX", [.gb50: "0.375"]), digits: 0) == 5)
        // A tier the storefront does not sell gives 0.
        #expect(SavingsMath.yearly(.tb6, in: entry("USD", [.gb50: "0.99"]), digits: 0) == 0)
    }

    // MARK: The USD table

    @Test("USD offers match the spec table", arguments: savingsUsdCases)
    func usdOffers(_ c: SavingsUsdCase) throws {
        let result = try offer(c.gigabytes, us)
        #expect(result.libraryGB == c.library)
        #expect(result.fits == c.fits)
        #expect(result.smaller == c.smaller)
        #expect(result.deleteGB == c.delete)
        #expect(result.currency == "USD")
        #expect(result.digits == 0)
        #expect(result.pricesKey == "USA")
        #expect(result.photos == 44_801)
        #expect(result.videos == 3_412)
        for (index, years) in [1, 5, 10].enumerated() {
            #expect(result.cost(years: years) == Decimal(c.cost[index]), "cost \(years)")
            #expect(result.saving(years: years) == Decimal(c.save[index]), "saving \(years)")
        }
        #expect(result.yearlySaving == Decimal(c.save[0]))
        #expect(result.yearlyCost == Decimal(c.cost[0]))
    }

    @Test("Skips: under 50 GB, 50 GB itself, and above 12 TB")
    func skips() {
        #expect(SavingsMath.offer(estimate: estimate(4), prices: us, pricesKey: "USA") == .failure(.underFifty))
        #expect(SavingsMath.offer(estimate: estimate(50), prices: us, pricesKey: "USA") == .failure(.underFifty))
        #expect(SavingsMath.offer(estimate: estimate(0), prices: us, pricesKey: "USA") == .failure(.underFifty))
        #expect(SavingsMath.offer(estimate: estimate(12_300), prices: us, pricesKey: "USA") == .failure(.overMax))
        #expect(SavingsMath.offer(estimate: estimate(50_000), prices: us, pricesKey: "USA") == .failure(.overMax))
    }

    @Test("The skip reasons are the analytics words")
    func skipWords() {
        #expect(SavingsSkipReason.allCases.map(\.rawValue) == ["underFifty", "overMax", "noFullAccess", "notReady"])
    }

    // MARK: Other currencies (the bundled table is the truth)

    @Test("Eurozone (DEU): 12 / 36 / 120 a year, saving 24 and 84")
    func euro() throws {
        let row = try table("DEU")
        #expect(row.entry.currency == "EUR")
        #expect(SavingsMath.digits(for: row.entry) == 0)
        let small = try offer(85, row.entry, key: row.key)
        #expect(small.currency == "EUR")
        #expect(small.yearlyCost == 36)
        #expect(small.yearlySaving == 24)
        #expect(SavingsMath.yearly(.gb50, in: row.entry, digits: 0) == 12)
        let big = try offer(310, row.entry, key: row.key)
        #expect(big.yearlyCost == 120)
        #expect(big.yearlySaving == 84)
    }

    @Test("United Kingdom (GBR): 12 / 36 / 108 a year, saving 24 and 72")
    func unitedKingdom() throws {
        let row = try table("GBR")
        #expect(row.entry.currency == "GBP")
        #expect(SavingsMath.yearly(.gb50, in: row.entry, digits: 0) == 12)
        let small = try offer(85, row.entry, key: row.key)
        #expect(small.yearlyCost == 36)
        #expect(small.yearlySaving == 24)
        let big = try offer(310, row.entry, key: row.key)
        #expect(big.yearlyCost == 108)
        #expect(big.yearlySaving == 72)
    }

    @Test("Japan (JPN): yen, no decimals, 2160 / 6480 / 21600 a year")
    func japan() throws {
        let row = try table("JPN")
        #expect(row.entry.currency == "JPY")
        #expect(SavingsMath.digits(for: row.entry) == 0)
        #expect(SavingsMath.yearly(.gb50, in: row.entry, digits: 0) == 2_160)
        let small = try offer(85, row.entry, key: row.key)
        #expect(small.yearlyCost == 6_480)
        #expect(small.yearlySaving == 4_320)
        #expect(small.digits == 0)
        let big = try offer(310, row.entry, key: row.key)
        #expect(big.yearlyCost == 21_600)
        #expect(big.yearlySaving == 15_120)
        #expect(big.saving(years: 10) == 151_200)
    }

    @Test("Brazil (BRA): 70.80 rounds to 71, 238.80 to 239, 802.80 to 803; saving 168 and 564")
    func brazil() throws {
        let row = try table("BRA")
        #expect(row.entry.currency == "BRL")
        #expect(SavingsMath.digits(for: row.entry) == 0)
        #expect(SavingsMath.yearly(.gb50, in: row.entry, digits: 0) == 71)
        #expect(SavingsMath.yearly(.gb200, in: row.entry, digits: 0) == 239)
        #expect(SavingsMath.yearly(.tb2, in: row.entry, digits: 0) == 803)
        let small = try offer(85, row.entry, key: row.key)
        #expect(small.yearlySaving == 168)
        let big = try offer(310, row.entry, key: row.key)
        #expect(big.yearlySaving == 564)
    }

    @Test("India (IND): 900 / 2628 / 8988 a year, saving 1728 and 6360")
    func india() throws {
        let row = try table("IND")
        #expect(row.entry.currency == "INR")
        #expect(SavingsMath.yearly(.gb50, in: row.entry, digits: 0) == 900)
        #expect(SavingsMath.yearly(.gb200, in: row.entry, digits: 0) == 2_628)
        #expect(SavingsMath.yearly(.tb2, in: row.entry, digits: 0) == 8_988)
        #expect(try offer(85, row.entry, key: row.key).yearlySaving == 1_728)
        #expect(try offer(310, row.entry, key: row.key).yearlySaving == 6_360)
    }

    @Test("Korea (KOR): no decimals, 13200 / 52800 / 168000 a year")
    func korea() throws {
        let row = try table("KOR")
        #expect(row.entry.currency == "KRW")
        #expect(SavingsMath.digits(for: row.entry) == 0)
        #expect(SavingsMath.yearly(.gb50, in: row.entry, digits: 0) == 13_200)
        #expect(try offer(85, row.entry, key: row.key).yearlySaving == 39_600)
        #expect(try offer(310, row.entry, key: row.key).yearlySaving == 115_200)
    }

    @Test("Default: nil, empty, unknown and ZZZ storefronts use the USD default and never skip")
    func defaultRow() throws {
        let shared = ICloudPriceTable.shared
        for code in [nil, "", "ZZZ", "zz"] as [String?] {
            let found = shared.entry(forStorefront: code)
            #expect(found.key == "default", "\(String(describing: code))")
            #expect(found.entry == shared.fallback)
            let result = try offer(85, found.entry, key: found.key)
            #expect(result.pricesKey == "default")
            #expect(result.currency == "USD")
            #expect(result.yearlySaving == 24)
        }
    }

    @Test("A synthetic entry with a small unit price shows 2 decimals")
    func smallNumberCurrency() throws {
        let small = entry("USD", [.gb50: "0.25", .gb200: "0.75", .tb2: "2.5", .tb6: "7.5", .tb12: "15"])
        let result = try offer(85, small, key: "TEST")
        #expect(result.digits == 2)
        #expect(result.yearlyCost == price("9.00"))
        #expect(result.yearlySaving == price("6.00"))
        let english = Locale(identifier: "en_US")
        #expect(result.money(result.yearlySaving, locale: english) == "$6.00")
        #expect(result.money(result.saving(years: 5), locale: english) == "$30.00")
    }

    @Test("A tier the storefront does not sell is skipped: 2,450 GB fits 12 TB, smaller is 2 TB")
    func missingTier() throws {
        let noSixTB = entry("USD", [.gb50: "0.99", .gb200: "2.99", .tb2: "9.99", .tb12: "59.99"])
        let result = try offer(2_450, noSixTB, key: "TEST")
        #expect(result.fits == .tb12)
        #expect(result.smaller == .tb2)
        #expect(result.yearlyCost == 720)
        #expect(result.yearlySaving == 600)
        #expect(result.deleteGB == SavingsMath.deleteGB(excess: (2_450 - 2_048) * ICloudTier.bytesPerGB))
    }

    @Test("A storefront with no 12 TB tier skips above 6 TB")
    func missingTopTier() {
        let noTop = entry("USD", [.gb50: "0.99", .gb200: "2.99", .tb2: "9.99", .tb6: "29.99"])
        #expect(SavingsMath.offer(estimate: estimate(6_150), prices: noTop, pricesKey: "T") == .failure(.overMax))
    }

    // MARK: Consistency sweep

    private var shownValues: [Int] {
        Array(stride(from: 55, through: 95, by: 5)) + Array(stride(from: 100, through: 12_280, by: 10))
    }

    @Test("Every shown size from 55 to 12,280 GB is consistent in the US and Japan tables")
    func consistencySweep() throws {
        let tables = [try table("USA"), try table("JPN")]
        for row in tables {
            for shown in shownValues {
                let bytes = Int64(shown) * ICloudTier.bytesPerGB
                let estimate = LibraryEstimate(photos: 10, videos: 10, bytes: bytes)
                let result = try SavingsMath.offer(estimate: estimate, prices: row.entry, pricesKey: row.key).get()
                #expect(result.libraryGB == shown, "\(row.key) \(shown)")
                #expect(result.fits.capacity >= shown, "\(row.key) \(shown) fits")
                #expect(shown - result.deleteGB <= result.smaller.capacity, "\(row.key) \(shown) delete")
                #expect(result.deleteGB % 5 == 0, "\(row.key) \(shown) multiple of 5")
                #expect(result.smaller.capacity < result.fits.capacity, "\(row.key) \(shown) order")
                let smallerYear = SavingsMath.yearly(result.smaller, in: row.entry, digits: result.digits)
                for years in [1, 5, 10] {
                    #expect(result.saving(years: years) == result.cost(years: years) - smallerYear * Decimal(years),
                            "\(row.key) \(shown) \(years) years")
                }
            }
        }
    }

    // MARK: Binary plans

    @Test("A library of 2,100 decimal GB fits the 2 TB plan")
    func decimal2100FitsTwoTerabytes() throws {
        let estimate = LibraryEstimate(photos: 10, videos: 10, bytes: 2_100_000_000_000)
        let result = try SavingsMath.offer(estimate: estimate, prices: us, pricesKey: "USA").get()
        #expect(result.fits == .tb2)
        #expect(result.libraryGB == 1_960)
    }

    @Test("The exact bytes pick the plan, and the shown numbers agree with it")
    func exactBytesPickThePlan() throws {
        #expect(try offer(200.4, us).fits == .tb2)
        #expect(try offer(200.4, us).libraryGB == 205)
        #expect(try offer(2_047, us).fits == .tb2)
        #expect(try offer(2_047, us).libraryGB == 2_045)
        #expect(try offer(52.4, us).fits == .gb200)
        #expect(try offer(52.4, us).libraryGB == 55)
    }

    @Test("Library minus delete always fits the smaller plan, for the shown and the exact size, 51 GB to 12 TB")
    func deleteAlwaysFits() throws {
        var gigabytes = 51.0
        while gigabytes <= 12_288 {
            let result = try offer(gigabytes, us)
            #expect(gib(gigabytes) <= result.fits.capacityBytes, "\(gigabytes) fits")
            #expect(gib(gigabytes) > result.smaller.capacityBytes, "\(gigabytes) needs no smaller plan")
            #expect(result.libraryGB <= result.fits.capacity && result.libraryGB > result.smaller.capacity, "\(gigabytes) shown")
            // The two shown numbers mix two units (the library in binary iCloud GB, the delete amount in decimal file
            // GB) and both are rounded, so this is only a rough check: the 2 TB and 6 TB plans may show 2 GB over.
            // The exact check below is the real one.
            let over = result.smaller == .tb2 || result.smaller == .tb6 ? 2 : 0
            #expect(result.libraryGB - result.deleteGB <= result.smaller.capacity + over, "\(gigabytes) delete, shown")
            #expect(gib(gigabytes) - Int64(result.deleteGB) * 1_000_000_000 <= result.smaller.capacityBytes,
                    "\(gigabytes) delete, exact")
            gigabytes += 0.7
        }
    }

    @Test("Delete is in the unit the app counts with: 1,000 GB says 860, 500 says 325, 300 says 110")
    func deleteInFileGigabytes() throws {
        #expect(try offer(1_000, us).deleteGB == 860)
        #expect(try offer(500, us).deleteGB == 325)
        #expect(try offer(300, us).deleteGB == 110)
    }

    @Test("A person who clears as many file GB as the screen says fits the smaller plan, at every size")
    func clearingWhatItSaysFits() throws {
        var gigabytes = 51.0
        while gigabytes <= 12_288 {
            let result = try offer(gigabytes, us)
            let left = gib(gigabytes) - Int64(result.deleteGB) * 1_000_000_000
            #expect(left <= result.smaller.capacityBytes, "\(gigabytes) exact")
            gigabytes += 0.7
        }
    }

    @Test("\"You cleared\" and the savings screen name the same GB for the same plan, 51 to 250 GB")
    func theTwoScreensNameOneAmount() throws {
        var compared = 0
        for quarter in (51 * 4)...(250 * 4) {
            let gigabytes = Double(quarter) / 4
            let saved = try offer(gigabytes, us)
            #expect(saved.libraryGB - saved.deleteGB <= saved.smaller.capacity, "\(gigabytes) shown")
            let screen = NextPlanMath.screen(librarySize: gib(gigabytes), clearedTotal: 1_000_000_000,
                                             clearedNow: 1_000_000_000)
            // Far from the plan the screen shows a near goal, and a full bar shows no amount.
            guard case .plan(let tier, let toGo, _) = screen, toGo > 0 else { continue }
            #expect(tier == saved.smaller, "\(gigabytes) plan")
            #expect(SavingsMath.deleteGB(excess: toGo) == saved.deleteGB, "\(gigabytes) amount")
            compared += 1
        }
        #expect(compared > 350)
        #expect(try offer(51, us).deleteGB == 5)
    }

    // MARK: Formatting

    @Test("money uses the storefront currency in the phone's number style")
    func formatting() throws {
        let jpy = try table("JPN")
        let yen = try offer(310, jpy.entry, key: jpy.key)
        let japanese = Locale(identifier: "ja_JP")
        let expectedYen = yen.yearlySaving.formatted(.currency(code: "JPY").grouping(.never).precision(.fractionLength(0)).locale(japanese))
        #expect(yen.money(yen.yearlySaving, locale: japanese) == expectedYen)
        #expect(!yen.money(yen.yearlySaving, locale: japanese).contains("."))

        let deu = try table("DEU")
        let euro = try offer(85, deu.entry, key: deu.key)
        let german = Locale(identifier: "de_DE")
        let expectedEuro = euro.yearlySaving.formatted(.currency(code: "EUR").grouping(.never).precision(.fractionLength(0)).locale(german))
        #expect(euro.money(euro.yearlySaving, locale: german) == expectedEuro)
        #expect(euro.money(euro.yearlySaving, locale: german).contains("€"))

        // A US storefront on a German phone: US dollars in the German number style.
        let usOffer = try offer(2_450, us)
        let expectedDollar = usOffer.saving(years: 5).formatted(.currency(code: "USD").grouping(.never).precision(.fractionLength(0)).locale(german))
        #expect(usOffer.money(usOffer.saving(years: 5), locale: german) == expectedDollar)

        // No thousands separator, in every number style (owner, 2026-12-30).
        let english = Locale(identifier: "en_US")
        #expect(usOffer.money(usOffer.saving(years: 10), locale: english) == "$2400")
        #expect(usOffer.money(usOffer.saving(years: 10), locale: german).contains("2400"))
    }

    @Test("No thousands separator: the digits of 1200 stand together, for 1, 5 and 10 years")
    func noThousandsSeparator() {
        for (years, yearly) in [(1, Decimal(1_200)), (5, 240), (10, 120)] {
            let result = SavingsOffer(libraryGB: 2_450, photos: 10, videos: 10, fits: .tb6, smaller: .tb2, deleteGB: 450,
                                      currency: "USD", digits: 0, pricesKey: "USA", yearlyCost: 2_400, yearlySaving: yearly)
            #expect(result.money(result.saving(years: years), locale: Locale(identifier: "en_US")) == "$1200")
            for id in ["en_US", "de_DE", "fr_FR", "pt_BR", "ja_JP", "hi_IN", "es_MX", "de_CH"] {
                let text = result.money(result.saving(years: years), locale: Locale(identifier: id))
                #expect(text.contains("1200"), "\(id), \(years) years: \(text)")
            }
        }
    }

    @Test("savingText is the saving of the picked years")
    func savingText() throws {
        let result = try offer(85, us)
        for years in [1, 5, 10] {
            #expect(result.savingText(years: years) == result.money(result.saving(years: years)))
        }
        #expect(result.money(24, locale: Locale(identifier: "en_US")) == "$24")
    }

    // MARK: Tiers

    @Test("Tier capacity and analytics words")
    func tiers() {
        #expect(ICloudTier.allCases.map(\.capacity) == [5, 50, 200, 2_048, 6_144, 12_288])
        #expect(ICloudTier.allCases.map(\.analyticsName) == ["5GB", "50GB", "200GB", "2TB", "6TB", "12TB"])
        #expect(ICloudTier.allCases.map(\.capacity) == ICloudTier.allCases.map(\.capacity).sorted())
    }

    @Test("displaySize names the tier with GB or TB")
    func displaySize() {
        #expect(ICloudTier.gb200.displaySize.contains("200"))
        #expect(ICloudTier.tb2.displaySize.contains("2"))
        #expect(!ICloudTier.tb2.displaySize.contains("2048"))
        #expect(ICloudTier.tb12.displaySize.contains("12"))
    }
}
