import Foundation
import CoreGraphics

// MARK: - Валюта
enum ResourceCurrency: String, Codable, CaseIterable {
    case gold
    case elixir
    case goldAndElixir
    case crystals
}

// MARK: - Приоритет целей воинов
enum TargetPriority: String, Codable {
    case defenses   // Пехотинец
    case any        // Ускоренный-ударник
    case storage    // КРАМПуС (хранилища, шахты, сборщики, ратуша с ресурсами)
}

// MARK: - Координаты на сетке 40x40
struct GridPoint: Codable, Hashable {
    var x: Int
    var y: Int
    
    static let zero = GridPoint(x: 0, y: 0)
}

struct GridSize: Codable, Hashable {
    var width: Int
    var height: Int
}

// MARK: - Типы зданий (10 категорий БД, без воинов и зелий)
enum BuildingType: String, Codable, CaseIterable, Identifiable {
    case townHall
    case wall
    case builderHut
    case cannon
    case xBow
    case curser
    case goldMine
    case elixirCollector
    case goldStorage
    case elixirStorage
    case barracks
    case alchemy
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .townHall:        return "Ратуша"
        case .wall:            return "Стена"
        case .builderHut:      return "Дом строителя"
        case .cannon:          return "Пушка"
        case .xBow:            return "Арбалет (xBow)"
        case .curser:          return "CURSeR"
        case .goldMine:        return "Золотая шахта"
        case .elixirCollector: return "Сборщик эликсира"
        case .goldStorage:     return "Хранилище золота"
        case .elixirStorage:   return "Хранилище эликсира"
        case .barracks:        return "Казарма"
        case .alchemy:         return "Алхимия"
        }
    }
    
    var gridSize: GridSize {
        switch self {
        case .townHall:
            return GridSize(width: 4, height: 4)
        case .wall:
            return GridSize(width: 1, height: 1)
        case .builderHut, .goldMine, .elixirCollector,
                .goldStorage, .elixirStorage:
            return GridSize(width: 2, height: 2)
        case .cannon, .xBow, .curser,
                .barracks, .alchemy:
            return GridSize(width: 3, height: 3)
        }
    }
    
    var isDefense: Bool {
        switch self {
        case .cannon, .xBow, .curser: return true
        default: return false
        }
    }
    
    var isCollector: Bool {
        self == .goldMine || self == .elixirCollector
    }
    
    var isStorage: Bool {
        self == .goldStorage || self == .elixirStorage
    }
    
    var isLootable: Bool {
        isCollector || isStorage || self == .townHall
    }
    
    var maxLevel: Int {
        switch self {
        case .townHall, .wall, .builderHut,
                .goldStorage, .elixirStorage, .barracks:
            return 6
        case .cannon, .goldMine, .elixirCollector:
            return 22
        case .xBow:
            return 4
        case .curser:
            return 3
        case .alchemy:
            return 2
        }
    }
}

// MARK: - Характеристики уровня здания
struct BuildingLevelStats {
    let level: Int
    let requiredTH: Int
    let hp: Double
    let damage: Double              // Разовый урон за выстрел (для защитных зданий)
    let buildDurationRealSec: TimeInterval
    let cost: Double
    let currency: ResourceCurrency
    
    // Специфичные параметры подкатегорий
    let attackIntervalSec: Double?
    let attackRangeTiles: Double?
    let xBowFocusedIntervalSec: Double?
    let xBowFocusDurationSec: Double?
    let curserPercentPerTick: Double? // 0.0475 (4.75%) или 0.08 (8%) дважды: на 0.8с и 1.6с
    
    let collectorCapacity: Double?
    let collectorRatePerTHour: Double?
    let storageCapacity: Double?
    let barracksTroopCapacity: Int?
}

// MARK: - Экземпляр здания на базе
struct PlacedBuilding: Codable, Identifiable {
    var id: UUID = UUID()
    var type: BuildingType
    var level: Int
    var origin: GridPoint
    
    /// Накопленный ресурс (для шахт и сборщиков)
    var storedResource: Double = 0
    /// Идёт ли первичная постройка (true) или улучшение существующего (false)
    var isInitialConstruction: Bool = false
    /// Время завершения стройки/улучшения (nil = построено)
    var constructionEndTime: Date? = nil
    /// Изначальная длительность текущей стройки (для прогресс-бара)
    var constructionTotalDuration: TimeInterval = 0
    
    var isUnderConstruction: Bool {
        constructionEndTime != nil
    }
}

// MARK: - Типы воинов
enum TroopType: String, Codable, CaseIterable, Identifiable {
    case infantry       // Пехотинец
    case speedStriker   // Ускоренный-ударник
    case krampus        // КРАМПуС
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .infantry:     return "Пехотинец"
        case .speedStriker: return "Ускоренный-ударник"
        case .krampus:      return "КРАМПуС"
        }
    }
    
    var housingSpace: Int {
        switch self {
        case .infantry:     return 1
        case .speedStriker: return 3
        case .krampus:      return 2
        }
    }
    
    var priority: TargetPriority {
        switch self {
        case .infantry:     return .defenses
        case .speedStriker: return .any
        case .krampus:      return .storage
        }
    }
    
    var requiredBarracksLevel: Int {
        switch self {
        case .infantry:     return 1
        case .speedStriker: return 3
        case .krampus:      return 4
        }
    }
    
    var maxLevel: Int {
        switch self {
        case .infantry:     return 12
        case .speedStriker: return 8
        case .krampus:      return 6
        }
    }
}

    struct TroopLevelStats {
        let level: Int
        let requiredTH: Int
        let hp: Double
        let damage: Double
        let dps: Double
        let attackIntervalSec: Double
        let moveSpeedTilesPerSec: Double
        let dashSpeedTilesPerSec: Double?   // Для Ускоренного-ударника: 4.5 кл./с
        let rangeTiles: Double
        let trainTimeRealSec: TimeInterval
        let trainCostElixir: Double
        let upgradeCostElixir: Double
        let wallBreakMaxWallLevel: Int?     // Для Ускоренного-ударника (уровни 2, 3, 5, 7 -> стены 3, 4, 5, 6)
    }


// MARK: - Зелья (категория «Зелья», TH1–6)
enum PotionType: String, Codable, CaseIterable, Identifiable {
    case builderPotion  // Зелье строителей
    case resourcePotion // Зелье добычи
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .builderPotion:  return "Зелье строителей"
        case .resourcePotion: return "Зелье добычи"
        }
    }
    
    var crystalCost: Int {
        switch self {
        case .builderPotion:  return 75
        case .resourcePotion: return 95
        }
    }
    
    var maxInventoryLimit: Int {
        switch self {
        case .builderPotion:  return 8
        case .resourcePotion: return 5
        }
    }
    
    var isStackable: Bool {
        switch self {
        case .builderPotion:  return true
        case .resourcePotion: return false
        }
    }
}

struct ActivePotionBoost: Codable, Identifiable {
    var id: UUID = UUID()
    var type: PotionType
    var expiresAt: Date
}

// MARK: - Аренда зелий (строка «Аренда зелий» в БД, TH1–6)
enum RentalPotionType: String, Codable, CaseIterable, Identifiable {
    case meteor     // Метеоритное зелье
    case crystal    // Кристальное зелье
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .meteor:  return "Метеоритное зелье"
        case .crystal: return "Кристальное зелье"
        }
    }
    
    var rentCost: Double {
        switch self {
        case .meteor:  return 5     // 5 Кристаллов
        case .crystal: return 9500  // 9500 Золота
        }
    }
    
    var rentCurrency: ResourceCurrency {
        switch self {
        case .meteor:  return .crystals
        case .crystal: return .gold
        }
    }
}

struct RentedPotion: Codable, Identifiable {
    var id: UUID = UUID()
    var type: RentalPotionType
    var expiresAt: Date
}

// MARK: - Награда из лутбокса (Сундук, 175 Кристаллов)
enum LootboxReward: Equatable {
    case gold(Double)
    case elixir(Double)
    case crystals(Int)
    case potion(PotionType, count: Int)
    case rentalPotion(RentalPotionType, count: Int)
    
    var description: String {
        switch self {
        case .gold(let amount):
            return "+\(Int(amount)) золота"
        case .elixir(let amount):
            return "+\(Int(amount)) эликсира"
        case .crystals(let amount):
            return "+\(amount) 💎"
        case .potion(let type, let count):
            return "\(type.displayName) ×\(count)"
        case .rentalPotion(let type, let count):
            return "\(type.displayName) ×\(count)"
        }
    }
}

// MARK: - Кошелёк игрока
struct Wallet: Codable {
    var gold: Double
    var elixir: Double
    var crystals: Int
    var maxGold: Double
    var maxElixir: Double
}

// MARK: - Состояние сохранения деревни (обратно совместимо с текущим JSON)
struct VillageSaveData: Codable {
    var buildings: [PlacedBuilding]
    var wallet: Wallet
    var lastSavedAt: Date
    
    // Новые поля БД (декодируются безопасно, если отсутствуют в старом сейве)
    var potionInventory: [PotionType: Int]
    var activeBoosts: [ActivePotionBoost]
    var rentedPotions: [RentedPotion]
    var rentalCooldowns: [RentalPotionType: Date]
    var troopLevels: [TroopType: Int]
    var armyRoster: [TroopType: Int]
    
    init(
        buildings: [PlacedBuilding],
        wallet: Wallet,
        lastSavedAt: Date = Date(),
        potionInventory: [PotionType: Int] = [:],
        activeBoosts: [ActivePotionBoost] = [],
        rentedPotions: [RentedPotion] = [],
        rentalCooldowns: [RentalPotionType: Date] = [:],
        troopLevels: [TroopType: Int] = [.infantry: 1, .speedStriker: 1, .krampus: 1],
        armyRoster: [TroopType: Int] = [:]
    ) {
        self.buildings = buildings
        self.wallet = wallet
        self.lastSavedAt = lastSavedAt
        self.potionInventory = potionInventory
        self.activeBoosts = activeBoosts
        self.rentedPotions = rentedPotions
        self.rentalCooldowns = rentalCooldowns
        self.troopLevels = troopLevels
        self.armyRoster = armyRoster
    }
    
    enum CodingKeys: String, CodingKey {
        case buildings, wallet, lastSavedAt
        case potionInventory, activeBoosts, rentedPotions, rentalCooldowns, troopLevels, armyRoster
    }
    
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        buildings = try c.decode([PlacedBuilding].self, forKey: .buildings)
        wallet = try c.decode(Wallet.self, forKey: .wallet)
        lastSavedAt = try c.decodeIfPresent(Date.self, forKey: .lastSavedAt) ?? Date()
        potionInventory = try c.decodeIfPresent([PotionType: Int].self, forKey: .potionInventory) ?? [:]
        activeBoosts = try c.decodeIfPresent([ActivePotionBoost].self, forKey: .activeBoosts) ?? []
        rentedPotions = try c.decodeIfPresent([RentedPotion].self, forKey: .rentedPotions) ?? []
        rentalCooldowns = try c.decodeIfPresent([RentalPotionType: Date].self, forKey: .rentalCooldowns) ?? [:]
        troopLevels = try c.decodeIfPresent([TroopType: Int].self, forKey: .troopLevels)
        ?? [.infantry: 1, .speedStriker: 1, .krampus: 1]
        armyRoster = try c.decodeIfPresent([TroopType: Int].self, forKey: .armyRoster) ?? [:]
    }
}
