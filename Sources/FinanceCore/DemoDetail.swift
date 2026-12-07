import Foundation

// The demo's detail: what's on its receipts, and its utility bills line by line. All made up.

/// A product the demo household buys.
struct DemoProduct {
    var name: String
    /// As printed on the receipt.
    var text: String
    var price: Double
    var unit: String
    /// Sold by weight: the quantity is this range of kilograms.
    var kg: ClosedRange<Double>? = nil
    var category: String
    var taxed = false
    /// How likely it is to be on a trip's list.
    var weight = 1.0
}

enum DemoShop {
    static let groceries: [DemoProduct] = [
        DemoProduct(name: "Milk 2% 4L", text: "MILK 2% 4L", price: 6.49, unit: "jug", category: "Groceries", weight: 5),
        DemoProduct(name: "Eggs large 12", text: "EGGS LRG 12", price: 4.79, unit: "carton", category: "Groceries", weight: 3),
        DemoProduct(name: "Whole wheat bread", text: "WW BREAD 675G", price: 3.49, unit: "loaf", category: "Groceries", weight: 4),
        DemoProduct(name: "Bananas", text: "BANANAS", price: 1.74, unit: "kg", kg: 0.9...1.9, category: "Groceries", weight: 5),
        DemoProduct(name: "Gala apples", text: "APPLES GALA", price: 4.39, unit: "kg", kg: 0.8...1.6, category: "Groceries", weight: 3),
        DemoProduct(name: "Chicken breast", text: "CHKN BRST BNLS", price: 15.40, unit: "kg", kg: 0.8...1.5, category: "Groceries", weight: 3),
        DemoProduct(name: "Lean ground beef", text: "GRD BEEF LEAN", price: 13.20, unit: "kg", kg: 0.45...0.95, category: "Groceries", weight: 2),
        DemoProduct(name: "Salmon fillet", text: "ATL SALMON FLT", price: 24.20, unit: "kg", kg: 0.4...0.8, category: "Groceries", weight: 1),
        DemoProduct(name: "Bacon 375g", text: "BACON 375G", price: 6.99, unit: "pack", category: "Groceries", weight: 1),
        DemoProduct(name: "Cheddar 700g", text: "CHEDDAR MED 700G", price: 9.99, unit: "block", category: "Groceries", weight: 2),
        DemoProduct(name: "Greek yogurt 750g", text: "GRK YOGURT 750G", price: 5.99, unit: "tub", category: "Groceries", weight: 2),
        DemoProduct(name: "Butter 454g", text: "BUTTER SALTED", price: 6.49, unit: "pack", category: "Groceries", weight: 1.5),
        DemoProduct(name: "Spaghetti 900g", text: "SPAGHETTI 900G", price: 2.99, unit: "box", category: "Groceries", weight: 1.5),
        DemoProduct(name: "Pasta sauce", text: "PASTA SCE 650ML", price: 3.49, unit: "jar", category: "Groceries", weight: 1.5),
        DemoProduct(name: "Basmati rice 4kg", text: "BASMATI 4KG", price: 11.99, unit: "bag", category: "Groceries", weight: 0.4),
        DemoProduct(name: "Oat cereal", text: "CHEERIOS 570G", price: 5.99, unit: "box", category: "Groceries", weight: 1.5),
        DemoProduct(name: "Peanut butter 1kg", text: "PNUT BUTTER 1KG", price: 6.99, unit: "jar", category: "Groceries", weight: 0.6),
        DemoProduct(name: "Coffee beans 907g", text: "COFFEE WB 907G", price: 17.99, unit: "bag", category: "Groceries", weight: 0.6),
        DemoProduct(name: "Orange juice", text: "OJ 1.54L", price: 4.49, unit: "carton", category: "Groceries", weight: 1.5),
        DemoProduct(name: "Strawberries 1lb", text: "STRAWBERRIES 1LB", price: 4.99, unit: "pack", category: "Groceries", weight: 1.5),
        DemoProduct(name: "Grapes", text: "GRAPES RED", price: 6.59, unit: "kg", kg: 0.6...1.2, category: "Groceries", weight: 1),
        DemoProduct(name: "Broccoli", text: "BROCCOLI", price: 2.99, unit: "bunch", category: "Groceries", weight: 2),
        DemoProduct(name: "Carrots 2lb", text: "CARROTS 2LB", price: 2.49, unit: "bag", category: "Groceries", weight: 1.5),
        DemoProduct(name: "Potatoes 10lb", text: "POTATOES 10LB", price: 6.99, unit: "bag", category: "Groceries", weight: 0.7),
        DemoProduct(name: "Yellow onions 3lb", text: "ONIONS YLW 3LB", price: 3.49, unit: "bag", category: "Groceries", weight: 1),
        DemoProduct(name: "Romaine lettuce", text: "ROMAINE HEARTS", price: 4.49, unit: "pack", category: "Groceries", weight: 1.5),
        DemoProduct(name: "Tomatoes on the vine", text: "TOM ON VINE", price: 5.49, unit: "kg", kg: 0.5...1.0, category: "Groceries", weight: 1.5),
        DemoProduct(name: "Avocados 4 pack", text: "AVOCADO 4PK", price: 5.99, unit: "bag", category: "Groceries", weight: 1),
        DemoProduct(name: "Cucumber", text: "CUCUMBER ENG", price: 1.49, unit: "each", category: "Groceries", weight: 1.5),
        DemoProduct(name: "Frozen peas 750g", text: "FRZ PEAS 750G", price: 3.29, unit: "bag", category: "Groceries", weight: 0.8),
        DemoProduct(name: "Frozen pizza", text: "FRZ PIZZA DLX", price: 7.99, unit: "each", category: "Groceries", weight: 1),
        DemoProduct(name: "Tortillas 10 pack", text: "TORTILLA LG 10", price: 4.29, unit: "pack", category: "Groceries", weight: 1),
        DemoProduct(name: "Hummus", text: "HUMMUS 454G", price: 4.99, unit: "tub", category: "Groceries", weight: 0.8),
        DemoProduct(name: "Ice cream 1.5L", text: "ICE CREAM 1.5L", price: 6.99, unit: "tub", category: "Groceries", weight: 0.7),
        DemoProduct(name: "Potato chips", text: "CHIPS ORIG 235G", price: 4.49, unit: "bag", category: "Groceries", taxed: true, weight: 1.2),
        DemoProduct(name: "Sparkling water 12 pack", text: "SPRK WATER 12PK", price: 6.49, unit: "case", category: "Groceries", taxed: true, weight: 1),
        DemoProduct(name: "Paper towels 6 rolls", text: "PAPER TWL 6RL", price: 9.99, unit: "pack", category: "Household supplies", taxed: true, weight: 0.5),
        DemoProduct(name: "Toilet paper 12 rolls", text: "BATH TISSUE 12", price: 12.99, unit: "pack", category: "Household supplies", taxed: true, weight: 0.4),
        DemoProduct(name: "Dish soap", text: "DISH LIQ 709ML", price: 3.99, unit: "bottle", category: "Household supplies", taxed: true, weight: 0.4),
        DemoProduct(name: "Laundry detergent", text: "LNDRY DET 2.95L", price: 14.99, unit: "jug", category: "Household supplies", taxed: true, weight: 0.3),
        DemoProduct(name: "Garbage bags", text: "GARBAGE BAG 40", price: 8.99, unit: "box", category: "Household supplies", taxed: true, weight: 0.3)
    ]

    static let costco: [DemoProduct] = [
        DemoProduct(name: "Milk 2% 4L", text: "KS 2% MILK 4L", price: 5.69, unit: "jug", category: "Groceries", weight: 4),
        DemoProduct(name: "Eggs large 24", text: "KS LG EGGS 24", price: 8.49, unit: "carton", category: "Groceries", weight: 2),
        DemoProduct(name: "Croissants 12", text: "KS CROISSANT 12", price: 7.99, unit: "box", category: "Groceries", weight: 1.5),
        DemoProduct(name: "Rotisserie chicken", text: "ROTIS CHICKEN", price: 7.99, unit: "each", category: "Groceries", weight: 2),
        DemoProduct(name: "Salmon fillet", text: "KS ATL SALMON", price: 21.99, unit: "kg", kg: 1.1...1.6, category: "Groceries", weight: 1),
        DemoProduct(name: "Strawberries 2lb", text: "STRAWBERRY 2LB", price: 8.99, unit: "pack", category: "Groceries", weight: 1),
        DemoProduct(name: "Coffee beans 907g", text: "KS HOUSE BLEND", price: 15.99, unit: "bag", category: "Groceries", weight: 1),
        DemoProduct(name: "Greek yogurt 16 pack", text: "OIKOS 16X100G", price: 13.49, unit: "case", category: "Groceries", weight: 1),
        DemoProduct(name: "Basmati rice 10kg", text: "KS BASMATI 10KG", price: 21.99, unit: "bag", category: "Groceries", weight: 0.3),
        DemoProduct(name: "Toilet paper 30 rolls", text: "KS BATH TISSUE", price: 24.99, unit: "pack", category: "Household supplies", taxed: true, weight: 0.7),
        DemoProduct(name: "Paper towels 12 rolls", text: "KS PAPER TOWEL", price: 22.99, unit: "pack", category: "Household supplies", taxed: true, weight: 0.6),
        DemoProduct(name: "Laundry detergent 4.43L", text: "TIDE 4.43L", price: 26.99, unit: "jug", category: "Household supplies", taxed: true, weight: 0.4),
        DemoProduct(name: "Granola bars 48", text: "KS GRANOLA BAR", price: 12.99, unit: "box", category: "Groceries", taxed: true, weight: 0.8)
    ]

    static let pharmacy: [DemoProduct] = [
        DemoProduct(name: "Toothpaste", text: "COLGATE TP 120ML", price: 3.49, unit: "tube", category: "Health & wellness", taxed: true, weight: 1.5),
        DemoProduct(name: "Shampoo", text: "SHAMPOO 750ML", price: 7.99, unit: "bottle", category: "Health & wellness", taxed: true),
        DemoProduct(name: "Ibuprofen 100", text: "ADVIL 200MG 100", price: 14.99, unit: "bottle", category: "Health & wellness", taxed: true, weight: 0.6),
        DemoProduct(name: "Vitamin D 1000 IU", text: "VIT D 1000IU", price: 9.99, unit: "bottle", category: "Health & wellness", taxed: true, weight: 0.6),
        DemoProduct(name: "Children's Tylenol", text: "CHLD TYLENOL", price: 10.99, unit: "bottle", category: "Health & wellness", taxed: true, weight: 0.5),
        DemoProduct(name: "Bandages", text: "BAND-AID 30", price: 5.49, unit: "box", category: "Health & wellness", taxed: true, weight: 0.5),
        DemoProduct(name: "Sunscreen SPF 50", text: "SUNSCRN SPF50", price: 13.99, unit: "bottle", category: "Health & wellness", taxed: true, weight: 0.5),
        DemoProduct(name: "Deodorant", text: "DEODORANT", price: 6.49, unit: "stick", category: "Health & wellness", taxed: true),
        DemoProduct(name: "Potato chips", text: "CHIPS ORIG 235G", price: 3.99, unit: "bag", category: "Groceries", taxed: true, weight: 0.6),
        DemoProduct(name: "Milk 2% 4L", text: "MILK 2% 4L", price: 6.79, unit: "jug", category: "Groceries", weight: 0.6)
    ]

    /// What a store charges compared with the usual price.
    static func factor(_ store: String) -> Double {
        switch store {
        case "Costco Wholesale": 1.0
        case "Real Canadian Superstore": 0.95
        case "Safeway": 1.08
        case "Sobeys": 1.06
        case "Calgary Co-op": 1.04
        case "Save-On-Foods": 1.05
        default: 1.0
        }
    }

    /// A receipt's lines (with GST last) for one trip. `cid` turns a category name into its id; `items` holds the
    /// catalogue, added to as products are first bought. Prices rise about 3.5% a year from `start`.
    static func trip(store: String, day: Day, start: Day, big: Bool, rng: inout DemoRandom,
                     cid: (String) -> UUID?, items: inout [CatalogItem]) -> [LineItem] {
        let list = store == "Costco Wholesale" ? costco : store.contains("Drug") ? pharmacy : groceries
        let count = store == "Costco Wholesale" ? Int(rng.range(5, 12)) : store.contains("Drug") ? Int(rng.range(1, 5))
            : big ? Int(rng.range(10, 22)) : Int(rng.range(2, 7))
        let years = Double(start.days(until: day)) / 365.25
        let inflation = pow(1.035, years)
        var chosen: [DemoProduct] = []
        let total = list.reduce(0) { $0 + $1.weight }
        var tries = 0
        while chosen.count < min(count, list.count) && tries < 200 {
            tries += 1
            var x = rng.range(0, total)
            guard let p = list.first(where: { x -= $0.weight; return x <= 0 }) ?? list.last,
                  !chosen.contains(where: { $0.name == p.name }) else { continue }
            chosen.append(p)
        }
        var lines: [LineItem] = []
        var taxable = 0
        for p in chosen {
            let item: CatalogItem
            if let i = items.firstIndex(where: { $0.name == p.name }) {
                if !items[i].aliases.contains(p.text) { items[i].aliases.append(p.text) }
                item = items[i]
            } else {
                item = CatalogItem(name: p.name, categoryID: cid(p.category), unit: p.unit, aliases: [p.text])
                items.append(item)
            }
            // A sale now and then.
            let sale = rng.chance(0.12) ? 0.8 : 1.0
            let each = (p.price * factor(store) * inflation * sale * 100).rounded() / 100
            let qty = p.kg.map { (rng.range($0.lowerBound, $0.upperBound) * 1000).rounded() / 1000 } ?? (rng.chance(0.15) ? 2 : 1)
            let amount = Money.cents(each * qty)
            lines.append(LineItem(name: p.name, amount: amount, categoryID: item.categoryID, quantity: qty, unit: p.unit, itemID: item.id))
            if p.taxed { taxable += amount }
        }
        if taxable > 0 { lines.append(LineItem(name: "GST", amount: Int((Double(taxable) * 0.05).rounded()))) }
        return lines
    }
}

/// The demo's utility bills: how each is worked out, and the bills themselves.
enum DemoBills {
    static func elecUsage(_ m: Int) -> Double { [720, 640, 600, 520, 480, 500, 580, 560, 500, 560, 650, 740][m - 1] }
    static func gasUsage(_ m: Int) -> Double { [14, 12, 10, 7, 4.5, 3, 2.5, 2.5, 3.5, 6.5, 10, 13.5][m - 1] }
    static func waterUsage(_ m: Int) -> Double { [14, 13, 14, 15, 19, 24, 27, 25, 19, 15, 14, 14][m - 1] }

    /// Electricity and gas: energy by the kWh and GJ, distribution by the day, transmission by the unit, an admin fee, the city's
    /// access fee and GST.
    static func enmax() -> BillTemplate {
        let e = BillMeter(name: "Electricity", unit: "kWh", usage: (1...12).map(elecUsage))
        let g = BillMeter(name: "Natural gas", unit: "GJ", usage: (1...12).map(gasUsage))
        return BillTemplate(meters: [e, g], lines: [
            BillLine(name: "Electricity energy", basis: .usage, meterID: e.id, perUnit: 14.5, isUsage: true),
            BillLine(name: "Electricity distribution", basis: .daily, meterID: e.id, perDay: 92),
            BillLine(name: "Electricity transmission", basis: .usage, meterID: e.id, perUnit: 4.1),
            BillLine(name: "Administration fee", basis: .daily, meterID: e.id, perDay: 23),
            BillLine(name: "Gas energy", basis: .usage, meterID: g.id, perUnit: 310, isUsage: true),
            BillLine(name: "Gas distribution", basis: .daily, meterID: g.id, perDay: 104),
            BillLine(name: "Gas transmission", basis: .usage, meterID: g.id, perUnit: 128),
            BillLine(name: "Local access fee", basis: .fixed, fixed: 1_450),
            BillLine(name: "GST", basis: .tax, rate: 0.05)
        ])
    }

    /// Water by the cubic metre (and wastewater on the same meter), daily service charges, and waste and recycling.
    static func water() -> BillTemplate {
        let w = BillMeter(name: "Water", unit: "m³", usage: (1...12).map(waterUsage))
        return BillTemplate(meters: [w], lines: [
            BillLine(name: "Water", basis: .usage, meterID: w.id, perUnit: 205, isUsage: true),
            BillLine(name: "Wastewater", basis: .usage, meterID: w.id, perUnit: 245, isUsage: true),
            BillLine(name: "Water service charge", basis: .daily, perDay: 33),
            BillLine(name: "Wastewater service charge", basis: .daily, perDay: 42),
            BillLine(name: "Stormwater", basis: .daily, perDay: 48),
            BillLine(name: "Waste & recycling", basis: .fixed, fixed: 2_830)
        ])
    }

    /// Internet and two phone lines, a promotion that ran out in the spring, and GST. The phone payment carries
    /// no GST of its own here.
    static func telus(promoEnds: Day) -> BillTemplate {
        var device = BillLine(name: "Phone payment", basis: .fixed, fixed: 3_350)
        device.untaxed = true
        return BillTemplate(lines: [
            BillLine(name: "Internet 1 Gbps", basis: .fixed, fixed: 8_500),
            BillLine(name: "Mobile, 2 lines", basis: .fixed, fixed: 11_000),
            BillLine(name: "Bundle discount", basis: .fixed, fixed: -2_500, ends: promoEnds),
            device,
            BillLine(name: "GST", basis: .tax, rate: 0.05)
        ])
    }

    /// One bill, paid on `nominal`: this year's rates, usage near the usual for the month, and its meter readings.
    static func bill(_ base: BillTemplate, nominal: Day, start: Day, rng: inout DemoRandom) -> Bill {
        var t = base
        let year = start.year == nominal.year ? 0 : 1
        for i in t.lines.indices where year > 0 {
            switch t.lines[i].name {
            case "Electricity energy": t.lines[i].perUnit = 15.4
            case "Gas energy": t.lines[i].perUnit = 285
            case "Water service charge", "Wastewater service charge", "Stormwater": t.lines[i].perDay *= 1.04
            case "Mobile, 2 lines": t.lines[i].fixed = 11_500
            default: break
            }
        }
        var readings: [MeterReading] = []
        for i in t.meters.indices {
            var u = t.meters[i].usage
            let used = (u[nominal.month - 1] * rng.range(0.9, 1.1) * 10).rounded() / 10
            u[nominal.month - 1] = used
            t.meters[i].usage = u
            readings.append(MeterReading(meterID: t.meters[i].id, amount: used))
        }
        let date = nominal.adding(days: -12)
        return Bill(date: date, from: date.adding(days: -33), to: date.adding(days: -4), readings: readings,
                    lines: t.estimate(on: nominal))
    }
}
