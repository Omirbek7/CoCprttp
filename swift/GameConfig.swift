import Foundation

enum GameConfig {
    // MARK: - Временная шкала проекта (связана с GameTime из Мастер-документа)
    // 1 tSec = 1.6 с; 1 tMin = 38.4 tSec (61.44 с); 1 tHour = 61.44 tMin (3774.8736 с)
    static let secondsPerTSec: TimeInterval = GameTime.realSecondsPerTSec
    static let secondsPerTMin: TimeInterval = GameTime.realSecondsPerTMin
    static let secondsPerTHour: TimeInterval = GameTime.realSecondsPerTHour
    
    static func tSec(_ value: Double) -> TimeInterval { GameTime.tSecToRealSeconds(value) }
    static func tMin(_ value: Double) -> TimeInterval { value * secondsPerTMin }
    static func tHour(_ value: Double) -> TimeInterval { value * secondsPerTHour }
    
    // MARK: - Параметры карты и боя
    static let mapGridSize: Int = 40
    static let raidLootShare: Double = 0.06          // 6% от текущего наполнения каждого лутаемого здания
    static let krampusStorageMultiplier: Double = 3.5 // ×3.5 по хранилищам/шахтам/сборщикам
    static let krampusOtherMultiplier: Double = 0.45  // ×0.45 (-55%) по прочим зданиям
    
    // Ускорение затяжных боёв (при остатке <= 100 сек боя)
    static let battleOverdriveThresholdSec: TimeInterval = 100.0
    static let battleOverdriveAttackSpeedMultiplier: Double = 1.40 // +40% к скорости атаки (воины, герои, защита)
    static let battleOverdriveMoveSpeedMultiplier: Double = 1.45   // +45% к скорости передвижения (воины, герои)
    
    // MARK: - Лимиты по ТХ максимум (из колонки «Лимиты по ТХ максимум»)
    static func maxCount(of type: BuildingType, atTownHall th: Int) -> Int {
        let clampedTH = max(1, min(6, th))
        switch type {
        case .townHall:
            return 1
        case .wall:
            return [35, 55, 85, 105, 130, 150][clampedTH - 1]
        case .builderHut:
            return [1, 2, 2, 3, 3, 4][clampedTH - 1]
        case .cannon:
            return clampedTH >= 5 ? 2 : 1
        case .xBow:
            return clampedTH >= 3 ? 1 : 0
        case .curser:
            return clampedTH >= 6 ? 1 : 0
        case .goldMine, .elixirCollector:
            return [1, 1, 2, 3, 3, 4][clampedTH - 1]
        case .goldStorage, .elixirStorage:
            return 1
        case .barracks:
            return 1
        case .alchemy:
            return clampedTH >= 5 ? 1 : 0
        }
    }
    
    // MARK: - Снижение времени строительства от количества строителей (Дом строителя)
    // 1–2: 0%, 3: 3%, 4: 7.5%, 5: 13.5%, 6: 21%, 7+: 30%
    static func builderSpeedReduction(builderCount: Int) -> Double {
        switch builderCount {
        case ...2: return 0.00
        case 3:    return 0.03
        case 4:    return 0.075
        case 5:    return 0.135
        case 6:    return 0.21
        default:   return 0.30
        }
    }
    
    // Стоимость найма N-го строителя в кристаллах (1-й: 0, 2-й: 100, 3-й: 250, 4-й: 500, 5+: 1000)
    static func builderHireCost(nextBuilderNumber: Int) -> Int {
        switch nextBuilderNumber {
        case ...1: return 0
        case 2:    return 100
        case 3:    return 250
        case 4:    return 500
        default:   return 1000
        }
    }
    
    // MARK: - Доля ресурсов для кражи (% от максимального HP для не-добывающих зданий, столбец Q БД)
    static func lootPercentOfHP(for type: BuildingType, level: Int) -> Double {
        let lv = max(1, min(type.maxLevel, level))
        switch type {
        case .townHall:
            return [0.05, 0.07, 0.10, 0.14, 0.19, 0.25][lv - 1]
        case .wall:
            return [0.0, 0.0, 0.0, 0.0, 0.02, 0.03][lv - 1]
        case .builderHut:
            return [0.007, 0.013, 0.02, 0.028, 0.037, 0.047][lv - 1]
        case .cannon:
            if lv <= 9 { return 0.0 }
            if lv <= 19 { return 0.0045 }
            return 0.0055
        case .xBow:
            return [0.0, 0.0015, 0.0023, 0.0032][lv - 1]
        case .curser:
            return 0.0005
        case .barracks:
            return [0.01, 0.02, 0.03, 0.05, 0.08, 0.13][lv - 1]
        case .alchemy:
            return [0.01, 0.03][lv - 1]
        case .goldMine, .elixirCollector, .goldStorage, .elixirStorage:
            return 0.0 // Используют фиксированные 6% от текущего наполнения (raidLootShare)
        }
    }
    
    // MARK: - Зелья (категория «Зелья», TH1–6)
    static func potionDurationRealSec(_ type: PotionType) -> TimeInterval {
        switch type {
        case .builderPotion:  return tHour(1.2) // 4529.85 с (~75.5 мин)
        case .resourcePotion: return tHour(0.8) // 3019.90 с (~50.3 мин)
        }
    }
    
    /// Множитель скорости стройки от активных Зелий строителей (стакаются: ×3.5 за каждое активное)
    static func activeBuilderBoostMultiplier(activeBoosts: [ActivePotionBoost], now: Date = Date()) -> Double {
        let count = activeBoosts.filter { $0.type == .builderPotion && $0.expiresAt > now }.count
        guard count > 0 else { return 1.0 }
        return pow(3.5, Double(count))
    }
    
    /// Множитель добычи от Зелья добычи (не стакается: скорость ×4 и добыча за тик ×3 => ×12/tHour)
    static func activeResourceBoostMultiplier(activeBoosts: [ActivePotionBoost], now: Date = Date()) -> Double {
        let isActive = activeBoosts.contains { $0.type == .resourcePotion && $0.expiresAt > now }
        return isActive ? 12.0 : 1.0
    }
    
    // MARK: - Аренда зелий (строка «Аренда зелий» в БД, TH1–6)
    static let meteorSplashRadiusTiles: Double = 3.0
    
    static func meteorDamage(forTownHall th: Int) -> Double {
        let clampedTH = max(1, min(6, th))
        return [1900, 2500, 4850, 11750, 24350, 99870][clampedTH - 1]
    }
    
    static func rentalFreeIntervalRealSec(_ type: RentalPotionType) -> TimeInterval {
        switch type {
        case .meteor:  return tHour(0.75) // раз в 0.75 tHour
        case .crystal: return tHour(1.35) // раз в 1.35 tHour
        }
    }
    
    static func rentalExpiryRealSec(_ type: RentalPotionType) -> TimeInterval {
        switch type {
        case .meteor:  return tMin(10.0) // истекает через 10 tMin
        case .crystal: return tMin(3.0)  // истекает через 3 tMin
        }
    }
    
    static let crystalPotionRewardTable: [(crystals: Int, chance: Double)] = [
        (3, 0.55),
        (5, 0.27),
        (9, 0.09),
        (15, 0.05),
        (25, 0.03),
        (100, 0.01)
    ]
    
    static func rollCrystalPotionReward() -> Int {
        let r = Double.random(in: 0..<1)
        var cumulative = 0.0
        for entry in crystalPotionRewardTable {
            cumulative += entry.chance
            if r < cumulative { return entry.crystals }
        }
        return crystalPotionRewardTable.last?.crystals ?? 3
    }
    
    // MARK: - Лутбокс / Сундук (строка «Лутбокс» в БД, цена: 175 Кристаллов)
    static let lootboxCrystalCost: Int = 175
    
    static func rollLootbox() -> LootboxReward {
        let tier = Double.random(in: 0..<1)
        let sub = Double.random(in: 0..<1)
        
        if tier < 0.55 {
            // 55% — ресурсы: 15000 золота (37.5%), 15000 эликсира (37.5%), 20 кристаллов (25%)
            if sub < 0.375 { return .gold(15000) }
            if sub < 0.750 { return .elixir(15000) }
            return .crystals(20)
        } else if tier < 0.82 {
            // 27% — зелья по 1 шт (по 25% каждое)
            if sub < 0.25 { return .rentalPotion(.meteor, count: 1) }
            if sub < 0.50 { return .rentalPotion(.crystal, count: 1) }
            if sub < 0.75 { return .potion(.builderPotion, count: 1) }
            return .potion(.resourcePotion, count: 1)
        } else if tier < 0.91 {
            // 9% — ресурсы: 300000 золота (40%), 300000 эликсира (40%), 417 кристаллов (20%)
            if sub < 0.40 { return .gold(300000) }
            if sub < 0.80 { return .elixir(300000) }
            return .crystals(417)
        } else if tier < 0.96 {
            // 5% — зелья: Метеоритное 3 шт, Кристальное 2 шт, Строителя 2 шт, Добычи 3 шт (по 25%)
            if sub < 0.25 { return .rentalPotion(.meteor, count: 3) }
            if sub < 0.50 { return .rentalPotion(.crystal, count: 2) }
            if sub < 0.75 { return .potion(.builderPotion, count: 2) }
            return .potion(.resourcePotion, count: 3)
        } else if tier < 0.99 {
            // 3% — ресурсы: 1150000 золота (50%), 1150000 эликсира (50%)
            return sub < 0.50 ? .gold(1150000) : .elixir(1150000)
        } else {
            // 1% — 1533 кристаллов (15%), Кристальное зелье 5 шт (85%)
            return sub < 0.15 ? .crystals(1533) : .rentalPotion(.crystal, count: 5)
        }
    }
    
    // MARK: - Таланты Алхимии (TH5 Lv.1 и TH6 Lv.2)
    static func alchemyLevel(in buildings: [PlacedBuilding]) -> Int {
        buildings
            .filter { $0.type == .alchemy && !$0.isInitialConstruction }
            .map(\.level)
            .max() ?? 0
    }
    
    /// Бонус КРАМПуСа к объёму крадуемых ресурсов: базово 50% (TH4–5), с Алхимией Lv.2 (TH6) -> 85%
    static func krampusLootBonus(alchemyLevel: Int) -> Double {
        alchemyLevel >= 2 ? 0.85 : 0.50
    }
    
    /// Множитель урона Пехотинца по защитным зданиям с талантом «Ярость» (Алхимия Lv.1+)
    static func infantryDefenseDamageMultiplier(alchemyLevel: Int) -> Double {
        alchemyLevel >= 1 ? 1.25 : 1.0
    }
    
    /// Интервал атаки Пехотинца: 0.87 с базово, 0.76 с при Алхимии Lv.1+
    static func infantryAttackInterval(alchemyLevel: Int) -> Double {
        alchemyLevel >= 1 ? 0.76 : 0.87
    }
    
    // MARK: - Полная таблица уровней зданий (100% соответствие БД)
    static func stats(for type: BuildingType, level: Int) -> BuildingLevelStats {
        let lv = max(1, min(type.maxLevel, level))
        switch type {
        case .townHall:
            return townHallLevels[lv - 1]
        case .wall:
            return wallLevels[lv - 1]
        case .builderHut:
            return builderHutLevels[lv - 1]
        case .cannon:
            return cannonLevels[lv - 1]
        case .xBow:
            return xBowLevels[lv - 1]
        case .curser:
            return curserLevels[lv - 1]
        case .goldMine, .elixirCollector:
            return collectorLevels[lv - 1]
        case .goldStorage, .elixirStorage:
            return storageLevels[lv - 1]
        case .barracks:
            return barracksLevels[lv - 1]
        case .alchemy:
            return alchemyLevels[lv - 1]
        }
    }
    
    // 1. Ратуша (TH1–TH6)
    static let townHallLevels: [BuildingLevelStats] = [
        .init(level: 1, requiredTH: 1, hp: 1485,  damage: 0, buildDurationRealSec: 0,           cost: 0,        currency: .gold, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 2, requiredTH: 2, hp: 2153,  damage: 0, buildDurationRealSec: tMin(7.35),  cost: 15800,    currency: .gold, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 3, requiredTH: 3, hp: 3509,  damage: 0, buildDurationRealSec: tMin(22.05), cost: 47775,    currency: .gold, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 4, requiredTH: 4, hp: 6351,  damage: 0, buildDurationRealSec: tMin(73.5),  cost: 238875,   currency: .gold, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 5, requiredTH: 5, hp: 12639, damage: 0, buildDurationRealSec: tHour(7.35), cost: 2247260,  currency: .gold, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 6, requiredTH: 6, hp: 27427, damage: 0, buildDurationRealSec: tHour(88.2), cost: 15067500, currency: .gold, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil)
    ]
    
    // 2. Стены (TH1–TH6, без таймера)
    static let wallLevels: [BuildingLevelStats] = [
        .init(level: 1, requiredTH: 1, hp: 385,  damage: 0, buildDurationRealSec: 0, cost: 0,    currency: .gold, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 2, requiredTH: 2, hp: 520,  damage: 0, buildDurationRealSec: 0, cost: 258,    currency: .gold, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 3, requiredTH: 3, hp: 780,  damage: 0, buildDurationRealSec: 0, cost: 780,    currency: .gold, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 4, requiredTH: 4, hp: 1287, damage: 0, buildDurationRealSec: 0, cost: 3900,   currency: .gold, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 5, requiredTH: 5, hp: 2317, damage: 0, buildDurationRealSec: 0, cost: 36690,  currency: .gold, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 6, requiredTH: 6, hp: 4518, damage: 0, buildDurationRealSec: 0, cost: 246000, currency: .gold, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil)
    ]
    
    // 3. Дом строителя (TH1–TH6, без таймера, в кристаллах)
    static let builderHutLevels: [BuildingLevelStats] = [
        .init(level: 1, requiredTH: 1, hp: 470, damage: 0, buildDurationRealSec: 0, cost: 0,    currency: .crystals, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 2, requiredTH: 2, hp: 510, damage: 0, buildDurationRealSec: 0, cost: 100,  currency: .crystals, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 3, requiredTH: 3, hp: 553, damage: 0, buildDurationRealSec: 0, cost: 250,  currency: .crystals, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 4, requiredTH: 4, hp: 600, damage: 0, buildDurationRealSec: 0, cost: 500,  currency: .crystals, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 5, requiredTH: 5, hp: 651, damage: 0, buildDurationRealSec: 0, cost: 1000, currency: .crystals, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 6, requiredTH: 6, hp: 706, damage: 0, buildDurationRealSec: 0, cost: 1000, currency: .crystals, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil)
    ]
    
    // 4. Пушка (уровни 1–22, интервал 1.35 с -> 1.0395 с с ур.10 -> 0.800415 с с ур.20, дальность 9 кл.)
    static let cannonLevels: [BuildingLevelStats] = {
        let rows: [(lv: Int, th: Int, hp: Double, dmg: Double, time: TimeInterval, cost: Double)] = [
            (1,  1, 245,   54,   tMin(0.472),  1770),
            (2,  1, 268,   59,   tMin(0.472),  1770),
            (3,  1, 294,   65,   tMin(0.472),  1770),
            (4,  2, 329,   73,   tMin(1.18),   2537),
            (5,  2, 368,   82,   tMin(1.18),   2537),
            (6,  2, 412,   92,   tMin(1.18),   2537),
            (7,  3, 466,   104,  tMin(3.54),   7670),
            (8,  3, 528,   118,  tMin(3.54),   7670),
            (9,  3, 598,   134,  tMin(3.54),   7670),
            (10, 4, 707,   159,  tMin(11.8),   38350),
            (11, 4, 836,   188,  tMin(11.8),   38350),
            (12, 4, 989,   222,  tMin(11.8),   38350),
            (13, 4, 1210,  272,  tMin(11.8),   38350),
            (14, 4, 1480,  333,  tMin(11.8),   38350),
            (15, 4, 1814,  408,  tMin(11.8),   38350),
            (16, 5, 2304,  518,  tHour(1.18),  360785),
            (17, 5, 2926,  658,  tHour(1.18),  360785),
            (18, 5, 3716,  836,  tHour(1.18),  360785),
            (19, 6, 5115,  1151, tHour(14.16), 2419000),
            (20, 6, 7040,  1584, tHour(14.16), 2419000),
            (21, 6, 9690,  2180, tHour(14.16), 2419000),
            (22, 6, 13566, 3052, tHour(14.16), 2419000)
        ]
        return rows.map {
            let interval: Double
            if $0.lv <= 9 {
                interval = 1.35
            } else if $0.lv <= 19 {
                interval = 1.0395
            } else {
                interval = 0.800415
            }
            return BuildingLevelStats(
                level: $0.lv, requiredTH: $0.th, hp: $0.hp, damage: $0.dmg,
                buildDurationRealSec: $0.time, cost: $0.cost, currency: .gold,
                attackIntervalSec: interval, attackRangeTiles: 9.0,
                xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil,
                collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil
            )
        }
    }()
    
    // 5. Арбалет xBow (уровни 1–4, TH3–TH6, с ускорением после фокусирования)
    static let xBowLevels: [BuildingLevelStats] = [
        .init(level: 1, requiredTH: 3, hp: 865,   damage: 35,  buildDurationRealSec: tMin(5.22),   cost: 11310,   currency: .gold, attackIntervalSec: 0.50, attackRangeTiles: 11.0, xBowFocusedIntervalSec: 0.29, xBowFocusDurationSec: 2.50, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 2, requiredTH: 4, hp: 1470,  damage: 52,  buildDurationRealSec: tMin(17.4),   cost: 56550,   currency: .gold, attackIntervalSec: 0.45, attackRangeTiles: 11.0, xBowFocusedIntervalSec: 0.27, xBowFocusDurationSec: 2.25, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 3, requiredTH: 5, hp: 3455,  damage: 85,  buildDurationRealSec: tHour(1.74),  cost: 532005,  currency: .gold, attackIntervalSec: 0.40, attackRangeTiles: 11.0, xBowFocusedIntervalSec: 0.25, xBowFocusDurationSec: 2.00, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 4, requiredTH: 6, hp: 10365, damage: 153, buildDurationRealSec: tHour(20.88), cost: 3567000, currency: .gold, attackIntervalSec: 0.35, attackRangeTiles: 11.0, xBowFocusedIntervalSec: 0.23, xBowFocusDurationSec: 1.75, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil)
    ]
    
    // 6. CURSeR (уровни 1–3, TH6, интервал 2.0 с + двойное проклятие на 0.8с и 1.6с от текущего HP цели)
    static let curserLevels: [BuildingLevelStats] = [
        .init(level: 1, requiredTH: 6, hp: 3780, damage: 851,  buildDurationRealSec: tHour(18.24), cost: 3116000, currency: .gold, attackIntervalSec: 2.0, attackRangeTiles: 10.0, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: 0.0475, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 2, requiredTH: 6, hp: 5203, damage: 1171, buildDurationRealSec: tHour(18.24), cost: 3116000, currency: .gold, attackIntervalSec: 2.0, attackRangeTiles: 10.0, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: 0.0475, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 3, requiredTH: 6, hp: 7284, damage: 1639, buildDurationRealSec: tHour(18.24), cost: 3116000, currency: .gold, attackIntervalSec: 2.0, attackRangeTiles: 10.0, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: 0.0800, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil)
    ]
    
    // 7. Добытчики: Золотая шахта / Сборщик эликсира (уровни 1–22)
    static let collectorLevels: [BuildingLevelStats] = {
        let rows: [(lv: Int, th: Int, hp: Double, timeMin: Double, cost: Double, cap: Double, rate: Double)] = [
            (1,  1, 500,   0.5,   252,    1800,   117),
            (2,  2, 700,   0.7,   274,    1955,   127),
            (3,  2, 950,   0.95,  298,    2125,   138),
            (4,  2, 1200,  1.2,   323,    2310,   150),
            (5,  3, 1500,  1.5,   366,    2615,   170),
            (6,  3, 1800,  1.8,   414,    2960,   192),
            (7,  3, 2150,  2.15,  469,    3350,   218),
            (8,  4, 2500,  2.5,   559,    3995,   260),
            (9,  4, 2900,  2.9,   667,    4765,   310),
            (10, 4, 3300,  3.3,   795,    5680,   369),
            (11, 4, 4300,  4.3,   1010,   7215,   469),
            (12, 4, 5300,  5.3,   1283,   9165,   596),
            (13, 4, 6550,  6.55,  1630,   11640,  757),
            (14, 5, 7800,  7.8,   3835,   16180,  1052),
            (15, 5, 9300,  9.3,   5330,   22490,  1462),
            (16, 5, 10800, 10.8,  7409,   31260,  2032),
            (17, 5, 12550, 12.55, 11409,  48140,  3129),
            (18, 5, 14300, 14.3,  17570,  74135,  4819),
            (19, 5, 16300, 16.3,  27058,  114170, 7421),
            (20, 6, 18300, 18.3,  44646,  188380, 12245),
            (21, 6, 20300, 20.3,  73667,  310830, 20204),
            (22, 6, 22300, 22.3,  121550, 512870, 33337)
        ]
        return rows.map {
            BuildingLevelStats(
                level: $0.lv, requiredTH: $0.th, hp: $0.hp, damage: 0,
                buildDurationRealSec: tMin($0.timeMin), cost: $0.cost, currency: .goldAndElixir,
                attackIntervalSec: nil, attackRangeTiles: nil,
                xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil,
                collectorCapacity: $0.cap, collectorRatePerTHour: $0.rate,
                storageCapacity: nil, barracksTroopCapacity: nil
            )
        }
    }()
    
    // 8. Хранилища ресурсов (TH1–TH6, с исправленной стоимостью TH6 = 666 095)
    static let storageLevels: [BuildingLevelStats] = [
        .init(level: 1, requiredTH: 1, hp: 635,   damage: 0, buildDurationRealSec: tMin(0.635),  cost: 345,    currency: .goldAndElixir, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: 15246,    barracksTroopCapacity: nil),
        .init(level: 2, requiredTH: 2, hp: 1460,  damage: 0, buildDurationRealSec: tMin(1.46),   cost: 443,    currency: .goldAndElixir, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: 19566,    barracksTroopCapacity: nil),
        .init(level: 3, requiredTH: 3, hp: 2555,  damage: 0, buildDurationRealSec: tMin(2.555),  cost: 1285,   currency: .goldAndElixir, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: 56749,    barracksTroopCapacity: nil),
        .init(level: 4, requiredTH: 4, hp: 7793,  damage: 0, buildDurationRealSec: tMin(7.793),  cost: 6698,   currency: .goldAndElixir, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: 295772,   barracksTroopCapacity: nil),
        .init(level: 5, requiredTH: 5, hp: 19093, damage: 0, buildDurationRealSec: tMin(19.093), cost: 111210, currency: .goldAndElixir, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: 2901060,  barracksTroopCapacity: nil),
        .init(level: 6, requiredTH: 6, hp: 25776, damage: 0, buildDurationRealSec: tMin(25.776), cost: 666095, currency: .goldAndElixir, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: 17376035, barracksTroopCapacity: nil)
    ]
    
    // 9. Казарма (TH1–TH6, вместимость 5 -> 8 -> 12 -> 17 -> 23 -> 30)
    static let barracksLevels: [BuildingLevelStats] = [
        .init(level: 1, requiredTH: 1, hp: 785,  damage: 0, buildDurationRealSec: tMin(1.0),   cost: 3750,    currency: .elixir, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: 5),
        .init(level: 2, requiredTH: 2, hp: 1099, damage: 0, buildDurationRealSec: tMin(2.5),   cost: 5375,    currency: .elixir, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: 8),
        .init(level: 3, requiredTH: 3, hp: 1682, damage: 0, buildDurationRealSec: tMin(7.5),   cost: 16250,   currency: .elixir, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: 12),
        .init(level: 4, requiredTH: 4, hp: 2792, damage: 0, buildDurationRealSec: tMin(25.0),  cost: 81250,   currency: .elixir, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: 17),
        .init(level: 5, requiredTH: 5, hp: 4998, damage: 0, buildDurationRealSec: tHour(2.5),  cost: 764375,  currency: .elixir, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: 23),
        .init(level: 6, requiredTH: 6, hp: 9596, damage: 0, buildDurationRealSec: tHour(30.0), cost: 5125000, currency: .elixir, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: 30)
    ]
    
    // 10. Алхимия (TH5 Lv.1 и TH6 Lv.2)
    static let alchemyLevels: [BuildingLevelStats] = [
        .init(level: 1, requiredTH: 5, hp: 4960, damage: 0, buildDurationRealSec: tHour(1.05),  cost: 321038,  currency: .gold, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil),
        .init(level: 2, requiredTH: 6, hp: 6944, damage: 0, buildDurationRealSec: tHour(12.60), cost: 2152500, currency: .gold, attackIntervalSec: nil, attackRangeTiles: nil, xBowFocusedIntervalSec: nil, xBowFocusDurationSec: nil, curserPercentPerTick: nil, collectorCapacity: nil, collectorRatePerTHour: nil, storageCapacity: nil, barracksTroopCapacity: nil)
    ]
    
    // MARK: - Полная таблица уровней воинов (100% соответствие БД)
    static func troopStats(for type: TroopType, level: Int) -> TroopLevelStats {
        let lv = max(1, min(type.maxLevel, level))
        switch type {
        case .infantry:     return infantryLevels[lv - 1]
        case .speedStriker: return speedStrikerLevels[lv - 1]
        case .krampus:      return krampusLevels[lv - 1]
        }
    }
    
    // Пехотинец (уровни 1–12; найм: 10 эликсира)
    static let infantryLevels: [TroopLevelStats] = {
        let rows: [(lv: Int, th: Int, hp: Double, dmg: Double, dps: Double, time: TimeInterval, upgCost: Double)] = [
            (1,  1, 187,  20,  23,  tMin(0.12),  450),
            (2,  1, 211,  22,  25,  tMin(0.12),  450),
            (3,  2, 251,  25,  28,  tMin(0.30),  645),
            (4,  2, 299,  29,  33,  tMin(0.30),  645),
            (5,  3, 374,  35,  40,  tMin(0.90),  1950),
            (6,  3, 468,  42,  48,  tMin(0.90),  1950),
            (7,  4, 613,  53,  61,  tMin(3.00),  9750),
            (8,  4, 803,  67,  77,  tMin(3.00),  9750),
            (9,  5, 1100, 90,  103, tHour(0.30), 91725),
            (10, 5, 1507, 121, 139, tHour(0.30), 91725),
            (11, 6, 2155, 179, 206, tHour(3.60), 615000),
            (12, 6, 3082, 265, 305, tHour(3.60), 615000)
        ]
        return rows.map {
            TroopLevelStats(
                level: $0.lv, requiredTH: $0.th, hp: $0.hp, damage: $0.dmg, dps: $0.dps,
                attackIntervalSec: 0.87, moveSpeedTilesPerSec: 2.4, dashSpeedTilesPerSec: nil,
                rangeTiles: 0.75, trainTimeRealSec: $0.time,
                trainCostElixir: 10,
                upgradeCostElixir: $0.upgCost,
                wallBreakMaxWallLevel: nil
            )
        }
    }()
    
    // Ускоренный-ударник (уровни 1–8; найм: 30 эликсира)
    static let speedStrikerLevels: [TroopLevelStats] = {
        let rows: [(lv: Int, th: Int, hp: Double, dmg: Double, dps: Double, time: TimeInterval, upgCost: Double, wallMax: Int?)] = [
            (1, 3, 740,   78,  43,  tMin(1.95),  4225,    nil),
            (2, 3, 999,   90,  50,  tMin(1.95),  4225,    3),
            (3, 4, 1449,  108, 60,  tMin(6.50),  21125,   4),
            (4, 4, 2101,  130, 72,  tMin(6.50),  21125,   4),
            (5, 5, 3257,  163, 91,  tHour(0.65), 198738,  5),
            (6, 5, 5048,  204, 113, tHour(0.65), 198738,  5),
            (7, 6, 8329,  265, 147, tHour(7.80), 1332500, 6),
            (8, 6, 13743, 345, 192, tHour(7.80), 1332500, 6)
        ]
        return rows.map {
            TroopLevelStats(
                level: $0.lv, requiredTH: $0.th, hp: $0.hp, damage: $0.dmg, dps: $0.dps,
                attackIntervalSec: 1.80, moveSpeedTilesPerSec: 2.0, dashSpeedTilesPerSec: 4.5,
                rangeTiles: 0.30, trainTimeRealSec: $0.time,
                trainCostElixir: 30,
                upgradeCostElixir: $0.upgCost,
                wallBreakMaxWallLevel: $0.wallMax
            )
        }
    }()
    
    // КРАМПуС (уровни 1–6; найм: 25 эликсира)
    static let krampusLevels: [TroopLevelStats] = {
        let rows: [(lv: Int, th: Int, hp: Double, dmg: Double, dps: Double, time: TimeInterval, upgCost: Double)] = [
            (1, 4, 700,  48,  102, tMin(2.10),  6825),
            (2, 4, 826,  54,  115, tMin(2.10),  6825),
            (3, 5, 1008, 63,  134, tHour(0.21), 64208),
            (4, 5, 1230, 74,  158, tHour(0.21), 64208),
            (5, 6, 1574, 90,  192, tHour(2.52), 430500),
            (6, 6, 2015, 109, 232, tHour(2.52), 430500)
        ]
        return rows.map {
            TroopLevelStats(
                level: $0.lv, requiredTH: $0.th, hp: $0.hp, damage: $0.dmg, dps: $0.dps,
                attackIntervalSec: 0.47, moveSpeedTilesPerSec: 3.4, dashSpeedTilesPerSec: nil,
                rangeTiles: 0.30, trainTimeRealSec: $0.time,
                trainCostElixir: 25,
                upgradeCostElixir: $0.upgCost,
                wallBreakMaxWallLevel: nil
            )
        }
    }()
}
