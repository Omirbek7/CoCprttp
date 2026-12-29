import SwiftUI
import SpriteKit
import Combine

// MARK: - Главный контроллер состояния деревни и боя
@MainActor
final class GameController: ObservableObject, BaseSceneDelegate {
    @Published var saveData: VillageSaveData
    @Published var gameState: GameState = .villageIdle
    @Published var selectedBuildingID: UUID? = nil
    
    // Модальные окна UI
    @Published var showShopSheet = false
    @Published var showBarracksSheet = false
    @Published var showPotionsSheet = false
    @Published var showExchangeSheet = false
    @Published var statusBanner: String? = nil
    
    // Боевой HUD
    @Published var selectedDeployTroop: TroopType = .infantry
    @Published var isMeteorTargeting: Bool = false
    @Published var battleTimeRemaining: TimeInterval = 30
    @Published var battleDestruction: Int = 0
    @Published var battleStars: Int = 0
    @Published var battleGoldLooted: Double = 0
    @Published var battleElixirLooted: Double = 0
    @Published var lastBattleSummary: BattleSummary? = nil
    
    let scene: BaseScene
    private var tickTimer: AnyCancellable?
    
    private static var saveURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("village_save.json")
    }
    
    init() {
        let loaded = Self.loadFromDisk() ?? Self.makeStarterVillage()
        self.saveData = loaded
        
        let s = BaseScene(size: CGSize(width: 1024, height: 768))
        s.scaleMode = .resizeFill
        self.scene = s
        
        s.gameDelegate = self
        s.troopSpawnLevelProvider = { [weak self] type in
            self?.saveData.troopLevels[type] ?? 1
        }
        s.hasRemainingTroopsProvider = { [weak self] in
            guard let self else { return false }
            return self.saveData.armyRoster.values.reduce(0, +) > 0
        }
        
        processOfflineProgress()
        recalculateStorageCaps()
        syncScene()
        startEconomyLoop()
    }
    
    // MARK: - Вычисляемые свойства деревни
    var townHallLevel: Int {
        saveData.buildings
            .first(where: { $0.type == .townHall && !$0.isInitialConstruction })?
            .level ?? 1
    }
    
    var totalBuilders: Int {
        saveData.buildings.filter { $0.type == .builderHut }.count
    }
    
    var busyBuilders: Int {
        saveData.buildings.filter { $0.isUnderConstruction }.count
    }
    
    var freeBuilders: Int {
        max(0, totalBuilders - busyBuilders)
    }
    
    var barracksLevel: Int {
        saveData.buildings
            .first(where: { $0.type == .barracks && !$0.isInitialConstruction })?
            .level ?? 0
    }
    
    var maxArmyCapacity: Int {
        guard barracksLevel > 0 else { return 0 }
        return GameConfig.stats(for: .barracks, level: barracksLevel).barracksTroopCapacity ?? 5
    }
    
    var currentArmySpaceUsed: Int {
        TroopType.allCases.reduce(0) { sum, troop in
            sum + (saveData.armyRoster[troop] ?? 0) * troop.housingSpace
        }
    }
    
    var selectedBuilding: PlacedBuilding? {
        guard let id = selectedBuildingID else { return nil }
        return saveData.buildings.first(where: { $0.id == id })
    }
    
    func count(of type: BuildingType) -> Int {
        saveData.buildings.filter { $0.type == type }.count
    }
    
    // MARK: - Цикл экономики (1 раз в секунду) + оффлайн-прогресс
    private func startEconomyLoop() {
        tickTimer = Timer.publish(every: 1.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.advanceEconomy(byRealSeconds: 1.0, now: Date())
            }
    }
    
    private func processOfflineProgress() {
        let now = Date()
        let elapsed = max(0, now.timeIntervalSince(saveData.lastSavedAt))
        if elapsed > 1.0 {
            advanceEconomy(byRealSeconds: elapsed, now: now)
        }
    }
    
    private func advanceEconomy(byRealSeconds dt: TimeInterval, now: Date) {
        guard gameState == .villageIdle || gameState == .villageEdit else { return }
        var changed = false
        
        // 1. Очистка истёкших зелий и арендованных зелий
        let beforeBoosts = saveData.activeBoosts.count
        saveData.activeBoosts.removeAll { $0.expiresAt <= now }
        if saveData.activeBoosts.count != beforeBoosts { changed = true }
        
        let beforeRented = saveData.rentedPotions.count
        saveData.rentedPotions.removeAll { $0.expiresAt <= now }
        if saveData.rentedPotions.count != beforeRented { changed = true }
        
        // 2. Ускорение активных строек от Зелья строителей (×3.5 за каждое)
        let builderBoost = GameConfig.activeBuilderBoostMultiplier(activeBoosts: saveData.activeBoosts, now: now)
        let extraSpeedSeconds = max(0, builderBoost - 1.0) * dt
        
        for i in saveData.buildings.indices {
            if let end = saveData.buildings[i].constructionEndTime {
                let adjustedEnd = end.addingTimeInterval(-extraSpeedSeconds)
                if adjustedEnd <= now {
                    saveData.buildings[i].constructionEndTime = nil
                    saveData.buildings[i].constructionTotalDuration = 0
                    saveData.buildings[i].isInitialConstruction = false
                    changed = true
                } else if extraSpeedSeconds > 0 {
                    saveData.buildings[i].constructionEndTime = adjustedEnd
                }
            }
        }
        
        // 3. Добыча ресурсов в шахтах и сборщиках (1 tHour = 3774.8736 реальных секунд)
        let resourceBoost = GameConfig.activeResourceBoostMultiplier(activeBoosts: saveData.activeBoosts, now: now)
        let deltaTHour = (dt / GameConfig.secondsPerTHour) * resourceBoost
        
        for i in saveData.buildings.indices {
            let b = saveData.buildings[i]
            guard b.type.isCollector && !b.isInitialConstruction else { continue }
            let stats = GameConfig.stats(for: b.type, level: b.level)
            guard let rate = stats.collectorRatePerTHour, let cap = stats.collectorCapacity else { continue }
            if b.storedResource < cap {
                let before = Int(b.storedResource)
                saveData.buildings[i].storedResource = min(cap, b.storedResource + rate * deltaTHour)
                if Int(saveData.buildings[i].storedResource) != before {
                    changed = true
                }
            }
        }
        
        if changed {
            recalculateStorageCaps()
            syncScene()
            saveToDisk()
        }
    }
    
    func recalculateStorageCaps() {
        let thCap = GameConfig.stats(for: .storageCapacityHelper, level: townHallLevel).storageCapacity ?? 15246
        let goldStorageCap = saveData.buildings
            .filter { $0.type == .goldStorage && !$0.isInitialConstruction }
            .reduce(0.0) { $0 + (GameConfig.stats(for: .goldStorage, level: $1.level).storageCapacity ?? 0) }
        let elixirStorageCap = saveData.buildings
            .filter { $0.type == .elixirStorage && !$0.isInitialConstruction }
            .reduce(0.0) { $0 + (GameConfig.stats(for: .elixirStorage, level: $1.level).storageCapacity ?? 0) }
        
        saveData.wallet.maxGold = max(thCap, goldStorageCap)
        saveData.wallet.maxElixir = max(thCap, elixirStorageCap)
        saveData.wallet.gold = min(saveData.wallet.gold, saveData.wallet.maxGold)
        saveData.wallet.elixir = min(saveData.wallet.elixir, saveData.wallet.maxElixir)
    }
    
    // MARK: - Покупка и размещение нового здания
    func buyAndPlaceBuilding(_ type: BuildingType) {
        let maxAllowed = GameConfig.maxCount(of: type, atTownHall: townHallLevel)
        guard count(of: type) < maxAllowed else {
            showBanner("Достигнут лимит \(type.displayName) для TH\(townHallLevel) (\(maxAllowed))")
            return
        }
        
        let stats = GameConfig.stats(for: type, level: 1)
        let requiresBuilder = (type != .wall && type != .builderHut)
        if requiresBuilder && freeBuilders == 0 {
            showBanner("Нет свободных строителей!")
            return
        }
        
        let actualCost: Double
        if type == .builderHut {
            actualCost = Double(GameConfig.builderHireCost(nextBuilderNumber: count(of: .builderHut) + 1))
        } else {
            actualCost = stats.cost
        }
        
        guard spendResource(amount: actualCost, currency: stats.currency, forBuilding: type) else {
            showBanner("Недостаточно ресурсов")
            return
        }
        
        guard let spot = findFreeGridSpot(for: type) else {
            showBanner("Нет свободного места на карте 40×40")
            return
        }
        
        let reduction = GameConfig.builderSpeedReduction(builderCount: totalBuilders)
        let duration = stats.buildDurationRealSec * (1.0 - reduction)
        
        let newBuilding = PlacedBuilding(
            type: type,
            level: 1,
            origin: spot,
            storedResource: 0,
            isInitialConstruction: duration > 0,
            constructionEndTime: duration > 0 ? Date().addingTimeInterval(duration) : nil,
            constructionTotalDuration: duration
        )
        
        saveData.buildings.append(newBuilding)
        selectedBuildingID = newBuilding.id
        showShopSheet = false
        recalculateStorageCaps()
        syncScene()
        saveToDisk()
    }
    
    // MARK: - Улучшение и мгновенное ускорение выбранного здания
    // MARK: - Улучшение и мгновенное ускорение выбранного здания
    func upgradeSelectedBuilding() {
        guard let id = selectedBuildingID,
              let idx = saveData.buildings.firstIndex(where: { $0.id == id }) else { return }
        
        let building = saveData.buildings[idx]
        guard !building.isUnderConstruction else { return }
        guard building.level < building.type.maxLevel else {
            showBanner("Максимальный уровень")
            return
        }
        
        let currentStats = GameConfig.stats(for: building.type, level: building.level)
        let nextStats = GameConfig.stats(for: building.type, level: building.level + 1)
        
        if building.type != .townHall && nextStats.requiredTH > townHallLevel {
            showBanner("Требуется Ратуша TH\(nextStats.requiredTH)")
            return
        }
        
        // Стоимость и время улучшения берутся из строки текущего уровня (например, TH1 -> TH2 = 0, TH2 -> TH3 = 15 800)
        let upgradeCost = currentStats.cost
        let baseDuration = currentStats.buildDurationRealSec
        
        if building.type != .wall && baseDuration > 0 && freeBuilders == 0 {
            showBanner("Нет свободных строителей!")
            return
        }
        
        guard spendResource(amount: upgradeCost, currency: currentStats.currency, forBuilding: building.type) else {
            showBanner("Недостаточно ресурсов для улучшения")
            return
        }
        
        let reduction = GameConfig.builderSpeedReduction(builderCount: totalBuilders)
        let duration = baseDuration * (1.0 - reduction)
        
        saveData.buildings[idx].level += 1
        saveData.buildings[idx].isInitialConstruction = false
        if duration > 0 {
            saveData.buildings[idx].constructionEndTime = Date().addingTimeInterval(duration)
            saveData.buildings[idx].constructionTotalDuration = duration
        }
        
        recalculateStorageCaps()
        syncScene()
        saveToDisk()
    }
    
    func skipConstructionWithCrystals() {
        guard let id = selectedBuildingID,
              let idx = saveData.buildings.firstIndex(where: { $0.id == id }),
              let end = saveData.buildings[idx].constructionEndTime else { return }
        
        let remainingSec = max(0, end.timeIntervalSinceNow)
        let remainingTMin = remainingSec / GameConfig.secondsPerTMin
        let crystalPrice = max(1, Int(ceil(remainingTMin / 2.0))) // 1 💎 = 2 tMin
        
        guard saveData.wallet.crystals >= crystalPrice else {
            showBanner("Нужно \(crystalPrice) 💎")
            return
        }
        
        saveData.wallet.crystals -= crystalPrice
        saveData.buildings[idx].constructionEndTime = nil
        saveData.buildings[idx].constructionTotalDuration = 0
        saveData.buildings[idx].isInitialConstruction = false
        
        recalculateStorageCaps()
        syncScene()
        saveToDisk()
    }
    
    // MARK: - Зелья (покупка и активация)
    func buyPotion(_ type: PotionType) {
        let current = saveData.potionInventory[type] ?? 0
        guard current < type.maxInventoryLimit else {
            showBanner("Лимит инвентаря: \(type.maxInventoryLimit)")
            return
        }
        guard saveData.wallet.crystals >= type.crystalCost else {
            showBanner("Недостаточно кристаллов (\(type.crystalCost) 💎)")
            return
        }
        saveData.wallet.crystals -= type.crystalCost
        saveData.potionInventory[type] = current + 1
        saveToDisk()
    }
    
    func usePotion(_ type: PotionType) {
        let current = saveData.potionInventory[type] ?? 0
        guard current > 0 else { return }
        
        if !type.isStackable && saveData.activeBoosts.contains(where: { $0.type == type && $0.expiresAt > Date() }) {
            showBanner("Зелье добычи не стакается и уже активно")
            return
        }
        
        saveData.potionInventory[type] = current - 1
        let duration = GameConfig.potionDurationRealSec(type)
        saveData.activeBoosts.append(ActivePotionBoost(type: type, expiresAt: Date().addingTimeInterval(duration)))
        showBanner("\(type.displayName) активировано!")
        saveToDisk()
    }
    
    // MARK: - Аренда зелий (Метеоритное и Кристальное) и Лутбокс (Сундук 175 💎)
    func activeRentedCount(of type: RentalPotionType, now: Date = Date()) -> Int {
        saveData.rentedPotions.filter { $0.type == type && $0.expiresAt > now }.count
    }
    
    func rentalCooldownRemaining(of type: RentalPotionType, now: Date = Date()) -> TimeInterval {
        guard let nextFree = saveData.rentalCooldowns[type] else { return 0 }
        return max(0, nextFree.timeIntervalSince(now))
    }
    
    func claimFreeRentalPotion(_ type: RentalPotionType) {
        let now = Date()
        guard rentalCooldownRemaining(of: type, now: now) <= 0 else {
            showBanner("Бесплатная выдача ещё на таймере")
            return
        }
        let expiry = now.addingTimeInterval(GameConfig.rentalExpiryRealSec(type))
        saveData.rentedPotions.append(RentedPotion(type: type, expiresAt: expiry))
        saveData.rentalCooldowns[type] = now.addingTimeInterval(GameConfig.rentalFreeIntervalRealSec(type))
        showBanner("Получено: \(type.displayName)!")
        saveToDisk()
    }
    
    func rentPotion(_ type: RentalPotionType) {
        switch type.rentCurrency {
        case .crystals:
            let gems = Int(type.rentCost)
            guard saveData.wallet.crystals >= gems else {
                showBanner("Недостаточно кристаллов (\(gems) 💎)")
                return
            }
            saveData.wallet.crystals -= gems
        case .gold:
            guard saveData.wallet.gold >= type.rentCost else {
                showBanner("Недостаточно золота (\(Int(type.rentCost)))")
                return
            }
            saveData.wallet.gold -= type.rentCost
        default:
            return
        }
        let expiry = Date().addingTimeInterval(GameConfig.rentalExpiryRealSec(type))
        saveData.rentedPotions.append(RentedPotion(type: type, expiresAt: expiry))
        showBanner("Арендовано: \(type.displayName)")
        saveToDisk()
    }
    
    func useCrystalPotion() {
        let now = Date()
        guard let idx = saveData.rentedPotions.firstIndex(where: { $0.type == .crystal && $0.expiresAt > now }) else {
            showBanner("Нет активного Кристального зелья")
            return
        }
        saveData.rentedPotions.remove(at: idx)
        let reward = GameConfig.rollCrystalPotionReward()
        saveData.wallet.crystals += reward
        showBanner("Кристальное зелье: +\(reward) 💎!")
        saveToDisk()
    }
    
    func openLootbox() {
        guard saveData.wallet.crystals >= GameConfig.lootboxCrystalCost else {
            showBanner("Недостаточно кристаллов (\(GameConfig.lootboxCrystalCost) 💎)")
            return
        }
        saveData.wallet.crystals -= GameConfig.lootboxCrystalCost
        let reward = GameConfig.rollLootbox()
        let now = Date()
        
        switch reward {
        case .gold(let amount):
            saveData.wallet.gold = min(saveData.wallet.maxGold, saveData.wallet.gold + amount)
        case .elixir(let amount):
            saveData.wallet.elixir = min(saveData.wallet.maxElixir, saveData.wallet.elixir + amount)
        case .crystals(let amount):
            saveData.wallet.crystals += amount
        case .potion(let type, let count):
            let current = saveData.potionInventory[type] ?? 0
            saveData.potionInventory[type] = min(type.maxInventoryLimit, current + count)
        case .rentalPotion(let type, let count):
            let expiry = now.addingTimeInterval(GameConfig.rentalExpiryRealSec(type))
            for _ in 0..<count {
                saveData.rentedPotions.append(RentedPotion(type: type, expiresAt: expiry))
            }
        }
        
        showBanner("Сундук: \(reward.description)!")
        saveToDisk()
    }
    
    func toggleMeteorTargeting() {
        guard activeRentedCount(of: .meteor) > 0 else {
            isMeteorTargeting = false
            scene.setMeteorTargeting(false)
            showBanner("Нет активного Метеоритного зелья")
            return
        }
        isMeteorTargeting.toggle()
        scene.setMeteorTargeting(isMeteorTargeting)
        if isMeteorTargeting {
            showBanner("Нажмите на базу врага для сброса Метеора")
        }
    }
    
    // MARK: - Казарма: найм и апгрейд войск
    func trainTroop(_ type: TroopType) {
        guard barracksLevel >= type.requiredBarracksLevel else {
            showBanner("Требуется Казарма ур.\(type.requiredBarracksLevel)")
            return
        }
        guard currentArmySpaceUsed + type.housingSpace <= maxArmyCapacity else {
            showBanner("Недостаточно мест в отряде (\(currentArmySpaceUsed)/\(maxArmyCapacity))")
            return
        }
        let level = saveData.troopLevels[type] ?? 1
        let stats = GameConfig.troopStats(for: type, level: level)
        guard saveData.wallet.elixir >= stats.trainCostElixir else {
            showBanner("Недостаточно эликсира")
            return
        }
        
        saveData.wallet.elixir -= stats.trainCostElixir
        saveData.armyRoster[type] = (saveData.armyRoster[type] ?? 0) + 1
        saveToDisk()
    }
    
    func upgradeTroop(_ type: TroopType) {
        let currentLv = saveData.troopLevels[type] ?? 1
        guard currentLv < type.maxLevel else { return }
        let currentStats = GameConfig.troopStats(for: type, level: currentLv)
        let nextStats = GameConfig.troopStats(for: type, level: currentLv + 1)
        guard nextStats.requiredTH <= townHallLevel else {
            showBanner("Требуется Ратуша TH\(nextStats.requiredTH)")
            return
        }
        let upgradeCost = currentStats.upgradeCostElixir
        guard saveData.wallet.elixir >= upgradeCost else {
            showBanner("Нужно \(Int(upgradeCost)) эликсира")
            return
        }
        saveData.wallet.elixir -= upgradeCost
        saveData.troopLevels[type] = currentLv + 1
        saveToDisk()
    }
    
    // MARK: - Обменник кристаллов (500 ресурса = 1 💎; 1 💎 = 100 ресурса)
    func sellSurplusResource(isGold: Bool, amount: Double = 500) {
        if isGold {
            guard saveData.wallet.gold >= amount else { return }
            saveData.wallet.gold -= amount
            saveData.wallet.crystals += Int(amount / 500.0)
        } else {
            guard saveData.wallet.elixir >= amount else { return }
            saveData.wallet.elixir -= amount
            saveData.wallet.crystals += Int(amount / 500.0)
        }
        saveToDisk()
    }
    
    func buyResourceWithCrystals(isGold: Bool, crystals: Int = 5) {
        guard saveData.wallet.crystals >= crystals else { return }
        saveData.wallet.crystals -= crystals
        let gain = Double(crystals) * 100.0
        if isGold {
            saveData.wallet.gold = min(saveData.wallet.maxGold, saveData.wallet.gold + gain)
        } else {
            saveData.wallet.elixir = min(saveData.wallet.maxElixir, saveData.wallet.elixir + gain)
        }
        saveToDisk()
    }
    
    // MARK: - Переключение режима редактирования и старт боя
    func toggleEditMode() {
        gameState = (gameState == .villageEdit) ? .villageIdle : .villageEdit
        syncScene()
    }
    
    func startTestRaid() {
        guard currentArmySpaceUsed > 0 else {
            showBanner("Сначала наймите войска в Казарме!")
            return
        }
        let enemyBase = Self.generateTestEnemyBase(forTH: townHallLevel)
        let alchemyLv = GameConfig.alchemyLevel(in: saveData.buildings)
        
        if let firstAvailable = TroopType.allCases.first(where: { (saveData.armyRoster[$0] ?? 0) > 0 }) {
            selectedDeployTroop = firstAvailable
        }
        
        gameState = .battlePrep
        isMeteorTargeting = false
        lastBattleSummary = nil
        scene.enterBattle(enemyLayout: enemyBase, playerAlchemyLevel: alchemyLv, playerTownHallLevel: townHallLevel, defaultTroop: selectedDeployTroop)
    }
    
    func returnToVillageFromBattle() {
        isMeteorTargeting = false
        lastBattleSummary = nil
        gameState = .villageIdle
        syncScene()
        saveToDisk()
    }
    
    // MARK: - BaseSceneDelegate
    func sceneDidSelectBuilding(_ building: PlacedBuilding?) {
        selectedBuildingID = building?.id
    }
    
    func sceneDidHarvestResource(buildingID: UUID, type: BuildingType, amount: Double) {
        guard let idx = saveData.buildings.firstIndex(where: { $0.id == buildingID }) else { return }
        if type == .goldMine {
            let space = saveData.wallet.maxGold - saveData.wallet.gold
            let taken = min(amount, space)
            saveData.wallet.gold += taken
            saveData.buildings[idx].storedResource -= taken
        } else if type == .elixirCollector {
            let space = saveData.wallet.maxElixir - saveData.wallet.elixir
            let taken = min(amount, space)
            saveData.wallet.elixir += taken
            saveData.buildings[idx].storedResource -= taken
        }
        syncScene()
        saveToDisk()
    }
    
    func sceneDidMoveBuilding(buildingID: UUID, newOrigin: GridPoint) {
        guard let idx = saveData.buildings.firstIndex(where: { $0.id == buildingID }) else { return }
        saveData.buildings[idx].origin = newOrigin
        syncScene()
        saveToDisk()
    }
    
    func sceneDidDeployTroop(_ type: TroopType) -> Bool {
        let count = saveData.armyRoster[type] ?? 0
        guard count > 0 else { return false }
        saveData.armyRoster[type] = count - 1
        if saveData.armyRoster[type] == 0,
           let next = TroopType.allCases.first(where: { (saveData.armyRoster[$0] ?? 0) > 0 }) {
            selectedDeployTroop = next
            scene.setSelectedDeployTroop(next)
        }
        return true
    }
    
    func sceneDidConsumeMeteorPotion() -> Bool {
        let now = Date()
        guard let idx = saveData.rentedPotions.firstIndex(where: { $0.type == .meteor && $0.expiresAt > now }) else {
            isMeteorTargeting = false
            return false
        }
        saveData.rentedPotions.remove(at: idx)
        isMeteorTargeting = false
        saveToDisk()
        return true
    }
    
    func sceneDidUpdateBattleHUD(timeRemaining: TimeInterval, destructionPercent: Int, stars: Int, goldLooted: Double, elixirLooted: Double) {
        battleTimeRemaining = timeRemaining
        battleDestruction = destructionPercent
        battleStars = stars
        battleGoldLooted = goldLooted
        battleElixirLooted = elixirLooted
    }
    
    func sceneDidFinishBattle(summary: BattleSummary) {
        isMeteorTargeting = false
        saveData.wallet.gold = min(saveData.wallet.maxGold, saveData.wallet.gold + summary.goldLooted)
        saveData.wallet.elixir = min(saveData.wallet.maxElixir, saveData.wallet.elixir + summary.elixirLooted)
        lastBattleSummary = summary
        gameState = .battleResult
        saveToDisk()
    }
    
    // MARK: - Вспомогательные методы
    private func spendResource(amount: Double, currency: ResourceCurrency, forBuilding type: BuildingType) -> Bool {
        switch currency {
        case .gold:
            guard saveData.wallet.gold >= amount else { return false }
            saveData.wallet.gold -= amount
            return true
        case .elixir:
            guard saveData.wallet.elixir >= amount else { return false }
            saveData.wallet.elixir -= amount
            return true
        case .goldAndElixir:
            // Шахты строятся за эликсир, сборщики эликсира — за золото; хранилища аналогично
            if type == .goldMine || type == .goldStorage {
                guard saveData.wallet.elixir >= amount else { return false }
                saveData.wallet.elixir -= amount
            } else {
                guard saveData.wallet.gold >= amount else { return false }
                saveData.wallet.gold -= amount
            }
            return true
        case .crystals:
            let gems = Int(amount)
            guard saveData.wallet.crystals >= gems else { return false }
            saveData.wallet.crystals -= gems
            return true
        }
    }
    
    private func findFreeGridSpot(for type: BuildingType) -> GridPoint? {
        for y in BaseScene.buildMin...BaseScene.buildMax {
            for x in BaseScene.buildMin...BaseScene.buildMax {
                let pt = GridPoint(x: x, y: y)
                if scene.canPlace(type: type, at: pt, ignoring: nil, in: saveData.buildings) {
                    return pt
                }
            }
        }
        return nil
    }
    
    private func syncScene() {
        scene.renderVillage(buildings: saveData.buildings, state: gameState, selectedID: selectedBuildingID)
    }
    
    private func showBanner(_ text: String) {
        statusBanner = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            if self?.statusBanner == text { self?.statusBanner = nil }
        }
    }
    
    func saveToDisk() {
        saveData.lastSavedAt = Date()
        if let encoded = try? JSONEncoder().encode(saveData) {
            try? encoded.write(to: Self.saveURL, options: .atomic)
        }
    }
    
    private static func loadFromDisk() -> VillageSaveData? {
        guard let data = try? Data(contentsOf: saveURL) else { return nil }
        return try? JSONDecoder().decode(VillageSaveData.self, from: data)
    }
    
    // Стартовая деревня TH1
    static func makeStarterVillage() -> VillageSaveData {
        let starterBuildings: [PlacedBuilding] = [
            PlacedBuilding(type: .townHall, level: 1, origin: GridPoint(x: 19, y: 19)),
            PlacedBuilding(type: .builderHut, level: 1, origin: GridPoint(x: 15, y: 20)),
            PlacedBuilding(type: .goldMine, level: 1, origin: GridPoint(x: 15, y: 15), storedResource: 120),
            PlacedBuilding(type: .elixirCollector, level: 1, origin: GridPoint(x: 24, y: 15), storedResource: 120),
            PlacedBuilding(type: .goldStorage, level: 1, origin: GridPoint(x: 15, y: 24)),
            PlacedBuilding(type: .elixirStorage, level: 1, origin: GridPoint(x: 24, y: 24)),
            PlacedBuilding(type: .cannon, level: 1, origin: GridPoint(x: 19, y: 14)),
            PlacedBuilding(type: .barracks, level: 1, origin: GridPoint(x: 24, y: 19))
        ]
        return VillageSaveData(
            buildings: starterBuildings,
            wallet: Wallet(gold: 5000, elixir: 5000, crystals: 250, maxGold: 15246, maxElixir: 15246),
            armyRoster: [.infantry: 5]
        )
    }
    
    // Генератор базы врага: 100% допустимых зданий для текущего ТХ и точное число стен (35/55/85/105/130/150) без коллизий
    static func generateTestEnemyBase(forTH th: Int) -> [PlacedBuilding] {
        let clampedTH = max(1, min(6, th))
        var layout: [PlacedBuilding] = []
        
        var remaining: [BuildingType: Int] = [:]
        for type in BuildingType.allCases {
            remaining[type] = GameConfig.maxCount(of: type, atTownHall: clampedTH)
        }
        
        func canPlaceEnemy(_ type: BuildingType, at origin: GridPoint) -> Bool {
            let size = type.gridSize
            guard origin.x >= BaseScene.buildMin,
                  origin.y >= BaseScene.buildMin,
                  origin.x + size.width - 1 <= BaseScene.buildMax,
                  origin.y + size.height - 1 <= BaseScene.buildMax else {
                return false
            }
            let rectA = CGRect(x: origin.x, y: origin.y, width: size.width, height: size.height)
            for other in layout {
                let oSize = other.type.gridSize
                let rectB = CGRect(x: other.origin.x, y: other.origin.y, width: oSize.width, height: oSize.height)
                if rectA.intersects(rectB) { return false }
            }
            return true
        }
        
        func placeIfNeeded(_ type: BuildingType, at x: Int, _ y: Int, level: Int, loot: Double = 0) {
            guard (remaining[type] ?? 0) > 0 else { return }
            let pt = GridPoint(x: x, y: y)
            guard canPlaceEnemy(type, at: pt) else { return }
            layout.append(PlacedBuilding(type: type, level: level, origin: pt, storedResource: loot))
            remaining[type] = (remaining[type] ?? 1) - 1
        }
        
        let collectorLv = min(22, clampedTH * 3)
        let cannonLv = min(22, clampedTH * 3)
        let xBowLv = max(1, min(4, clampedTH - 2))
        let curserLv = max(1, min(3, clampedTH - 4))
        let alchemyLv = max(1, min(2, clampedTH - 4))
        
        // 1. Внутренняя цитадель (x: 15...26, y: 15...26)
        placeIfNeeded(.townHall, at: 19, 19, level: clampedTH, loot: Double(clampedTH * 4000))
        placeIfNeeded(.cannon, at: 19, 15, level: cannonLv)
        placeIfNeeded(.xBow, at: 19, 24, level: xBowLv)
        placeIfNeeded(.cannon, at: 15, 19, level: cannonLv)
        placeIfNeeded(.curser, at: 24, 19, level: curserLv)
        placeIfNeeded(.goldStorage, at: 16, 24, level: clampedTH, loot: Double(clampedTH * 6000))
        placeIfNeeded(.elixirStorage, at: 24, 24, level: clampedTH, loot: Double(clampedTH * 6000))
        
        // 2. Внешние сооружения (шахты, сборщики, казарма, алхимия, дома строителей — строго за пределами стен)
        let outerSpots: [(BuildingType, Int, Int, Int, Double)] = [
            (.goldMine, 9, 9, collectorLv, Double(clampedTH * 1500)),
            (.elixirCollector, 31, 9, collectorLv, Double(clampedTH * 1500)),
            (.goldMine, 9, 31, collectorLv, Double(clampedTH * 1500)),
            (.elixirCollector, 31, 31, collectorLv, Double(clampedTH * 1500)),
            (.goldMine, 19, 7, collectorLv, Double(clampedTH * 1500)),
            (.elixirCollector, 19, 33, collectorLv, Double(clampedTH * 1500)),
            (.goldMine, 7, 19, collectorLv, Double(clampedTH * 1500)),
            (.elixirCollector, 33, 19, collectorLv, Double(clampedTH * 1500)),
            (.barracks, 14, 7, min(6, clampedTH), 0),
            (.alchemy, 24, 7, alchemyLv, 0),
            (.builderHut, 6, 6, clampedTH, 0),
            (.builderHut, 34, 6, clampedTH, 0),
            (.builderHut, 6, 34, clampedTH, 0),
            (.builderHut, 34, 34, clampedTH, 0)
        ]
        for (type, x, y, lv, loot) in outerSpots {
            placeIfNeeded(type, at: x, y, level: lv, loot: loot)
        }
        
        // 3. Стены: ставим строго на свободные клетки в точном количестве для текущего TH (35/55/85/105/130/150)
        var wallSpots: [(Int, Int)] = []
        if clampedTH == 1 {
            // Компактная коробка вокруг Ратуши и Пушки (35 стен)
            for x in 17...24 {
                wallSpots.append((x, 14))
                wallSpots.append((x, 23))
            }
            for y in 15...22 {
                wallSpots.append((17, y))
                wallSpots.append((24, y))
            }
            for x in [18, 20, 22] {
                wallSpots.append((x, 13))
            }
        } else {
            // Внутренний замкнутый периметр цитадели (14...27, 14...27 -> 52 стены)
            for x in 14...27 {
                wallSpots.append((x, 14))
                wallSpots.append((x, 27))
            }
            for y in 15...26 {
                wallSpots.append((14, y))
                wallSpots.append((27, y))
            }
            // Внешний периметр бастионов (11...30, 11...30 -> 76 стен)
            for x in 11...30 {
                wallSpots.append((x, 11))
                wallSpots.append((x, 30))
            }
            for y in 12...29 {
                wallSpots.append((11, y))
                wallSpots.append((30, y))
            }
            // Перемычки отсеков между внутренним и внешним контуром
            for offset in [12, 13, 28, 29] {
                for c in [15, 19, 22, 26] {
                    wallSpots.append((c, offset))
                    wallSpots.append((offset, c))
                }
            }
        }
        
        for (wx, wy) in wallSpots {
            guard (remaining[.wall] ?? 0) > 0 else { break }
            placeIfNeeded(.wall, at: wx, wy, level: clampedTH)
        }
        
        return layout
    }
}

private extension BuildingType {
    static var storageCapacityHelper: BuildingType { .goldStorage }
}

// MARK: - Основной SwiftUI Overlay поверх SpriteView
struct ContentView: View {
    @StateObject private var game = GameController()
    
    var body: some View {
        ZStack {
            SpriteView(scene: game.scene)
                .ignoresSafeArea()
            
            VStack {
                topBar
                if let banner = game.statusBanner {
                    Text(banner)
                        .font(.subheadline.bold())
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                Spacer()
                bottomControls
            }
            .padding()
            
            if game.gameState == .battleResult, let summary = game.lastBattleSummary {
                battleResultOverlay(summary: summary)
            }
        }
        .sheet(isPresented: $game.showShopSheet) { shopSheet }
        .sheet(isPresented: $game.showBarracksSheet) { barracksSheet }
        .sheet(isPresented: $game.showPotionsSheet) { potionsSheet }
        .sheet(isPresented: $game.showExchangeSheet) { exchangeSheet }
    }
    
    // MARK: - Верхняя панель ресурсов / HUD боя
    @ViewBuilder
    private var topBar: some View {
        if game.gameState == .battlePrep || game.gameState == .battleActive {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(
                        game.gameState == .battlePrep
                        ? "Разведка: \(Int(ceil(game.battleTimeRemaining)))с"
                        : "Бой: \(Int(ceil(game.battleTimeRemaining)))с",
                        systemImage: "timer"
                    )
                    .font(.headline)
                    
                    if game.gameState == .battleActive && game.battleTimeRemaining <= GameConfig.battleOverdriveThresholdSec {
                        Text("⚡ ФОРСАЖ: АТК +40% • СКР +45%")
                            .font(.caption2.bold())
                            .foregroundStyle(.yellow)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                
                Text("Разрушение: \(game.battleDestruction)% (\(game.battleStars)★)")
                    .font(.headline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                
                Spacer()
                
                HStack(spacing: 12) {
                    Text("🟡 \(Int(game.battleGoldLooted))")
                    Text("🟣 \(Int(game.battleElixirLooted))")
                }
                .font(.subheadline.bold())
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                
                Button("Завершить") {
                    game.scene.surrenderBattle()
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
        } else {
            HStack(spacing: 12) {
                resourcePill(icon: "🏠", text: "TH\(game.townHallLevel)")
                resourcePill(icon: "🔨", text: "\(game.freeBuilders)/\(game.totalBuilders)")
                resourcePill(icon: "🟡", text: "\(Int(game.saveData.wallet.gold)) / \(Int(game.saveData.wallet.maxGold))")
                resourcePill(icon: "🟣", text: "\(Int(game.saveData.wallet.elixir)) / \(Int(game.saveData.wallet.maxElixir))")
                
                Button {
                    game.showExchangeSheet = true
                } label: {
                    resourcePill(icon: "💎", text: "\(game.saveData.wallet.crystals) +")
                }
                
                Spacer()
            }
        }
    }
    
    private func resourcePill(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Text(icon)
            Text(text).font(.subheadline.bold().monospacedDigit())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
    }
    
    // MARK: - Нижняя панель действий
    private func troopIconName(_ troop: TroopType) -> String {
        switch troop {
        case .infantry:     return "shield.fill"
        case .speedStriker: return "flame.fill"
        case .krampus:      return "sparkles"
        }
    }
    
    @ViewBuilder
    private var bottomControls: some View {
        if game.gameState == .battlePrep || game.gameState == .battleActive {
            HStack(spacing: 12) {
                ForEach(TroopType.allCases) { troop in
                    let count = game.saveData.armyRoster[troop] ?? 0
                    let lv = game.saveData.troopLevels[troop] ?? 1
                    let isSelected = (!game.isMeteorTargeting && game.selectedDeployTroop == troop)
                    Button {
                        game.isMeteorTargeting = false
                        game.selectedDeployTroop = troop
                        game.scene.setSelectedDeployTroop(troop)
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: troopIconName(troop))
                                .font(.caption)
                            Text(troop.displayName).font(.caption.bold())
                            Text("Ур.\(lv) • ×\(count)").font(.caption2)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            isSelected ? Color.accentColor : Color.secondary.opacity(0.3),
                            in: RoundedRectangle(cornerRadius: 12)
                        )
                        .foregroundStyle(.white)
                    }
                    .disabled(count == 0)
                }
                
                let meteorCount = game.activeRentedCount(of: .meteor)
                if meteorCount > 0 {
                    Button {
                        game.toggleMeteorTargeting()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "sparkle.magnifyingglass")
                                .font(.caption)
                            Text("Метеор").font(.caption.bold())
                            Text("×\(meteorCount)").font(.caption2)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            game.isMeteorTargeting ? Color.red : Color.orange.opacity(0.75),
                            in: RoundedRectangle(cornerRadius: 12)
                        )
                        .foregroundStyle(.white)
                    }
                }
            }
            .padding(10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        } else {
            VStack(spacing: 10) {
                if let selected = game.selectedBuilding {
                    selectedBuildingCard(selected)
                }
                
                HStack(spacing: 12) {
                    Button {
                        game.startTestRaid()
                    } label: {
                        Label("В бой!", systemImage: "flame.fill")
                            .font(.headline)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    
                    Button {
                        game.showBarracksSheet = true
                    } label: {
                        Label("Армия (\(game.currentArmySpaceUsed)/\(game.maxArmyCapacity))", systemImage: "person.3.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    
                    Button {
                        game.showPotionsSheet = true
                    } label: {
                        Label("Зелья", systemImage: "flask.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    
                    Button {
                        game.toggleEditMode()
                    } label: {
                        Label(game.gameState == .villageEdit ? "Готово" : "Расстановка", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                    }
                    .buttonStyle(.bordered)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                    
                    Spacer()
                    
                    Button {
                        game.showShopSheet = true
                    } label: {
                        Label("Магазин", systemImage: "hammer.fill")
                            .font(.headline)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                }
            }
        }
    }
    
    // Карточка выбранного здания
    private func selectedBuildingCard(_ b: PlacedBuilding) -> some View {
        let stats = GameConfig.stats(for: b.type, level: b.level)
        let resourceBoost = GameConfig.activeResourceBoostMultiplier(activeBoosts: game.saveData.activeBoosts)
        
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(b.type.displayName) • Ур. \(b.level)/\(b.type.maxLevel)")
                    .font(.headline)
                
                if b.type.isCollector,
                   let cap = stats.collectorCapacity,
                   let baseRate = stats.collectorRatePerTHour {
                    let effectiveRate = Int(round(baseRate * resourceBoost))
                    Text("\(Int(b.storedResource))/\(Int(cap)), производство \(effectiveRate) tHour")
                        .font(.caption.bold())
                        .foregroundStyle(b.type == .goldMine ? .yellow : .purple)
                } else {
                    Text("HP: \(Int(stats.hp))" + (stats.damage > 0 ? " • Урон: \(Int(stats.damage))" : ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            
            Spacer()
            
            if b.type.isCollector && b.storedResource >= 1 && !b.isInitialConstruction {
                Button("Собрать (\(Int(b.storedResource)))") {
                    game.sceneDidHarvestResource(buildingID: b.id, type: b.type, amount: b.storedResource)
                }
                .buttonStyle(.borderedProminent)
                .tint(b.type == .goldMine ? .yellow : .purple)
            }
            
            if let end = b.constructionEndTime {
                let remSec = max(0, end.timeIntervalSinceNow)
                let remTMin = remSec / GameConfig.secondsPerTMin
                let skipGems = max(1, Int(ceil(remTMin / 2.0)))
                Text(String(format: "Осталось: %.1f tMin", remTMin))
                    .font(.caption.bold())
                Button("Ускорить (\(skipGems) 💎)") {
                    game.skipConstructionWithCrystals()
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
            } else if b.level < b.type.maxLevel {
                let price = Int(stats.cost)
                Button(price == 0 ? "Улучшить (Бесплатно)" : "Улучшить (\(price))") {
                    game.upgradeSelectedBuilding()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
    
    // MARK: - Модальные окна (Магазин, Казарма, Зелья, Обменник, Итог боя)
    private var shopSheet: some View {
        NavigationStack {
            List(BuildingType.allCases) { type in
                let current = game.count(of: type)
                let maxCount = GameConfig.maxCount(of: type, atTownHall: game.townHallLevel)
                let stats = GameConfig.stats(for: type, level: 1)
                let cost = type == .builderHut
                ? Double(GameConfig.builderHireCost(nextBuilderNumber: current + 1))
                : stats.cost
                
                HStack {
                    VStack(alignment: .leading) {
                        Text(type.displayName).font(.headline)
                        Text("Построено: \(current) / \(maxCount) • Размер: \(type.gridSize.width)×\(type.gridSize.height)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(Int(cost) == 0 ? "Построить (Бесплатно)" : "Построить (\(Int(cost)))") {
                        game.buyAndPlaceBuilding(type)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(current >= maxCount)
                }
            }
            .navigationTitle("Магазин построек (TH\(game.townHallLevel))")
            .toolbar { Button("Закрыть") { game.showShopSheet = false } }
        }
    }
    
    private var barracksSheet: some View {
        NavigationStack {
            List(TroopType.allCases) { troop in
                let lv = game.saveData.troopLevels[troop] ?? 1
                let count = game.saveData.armyRoster[troop] ?? 0
                let stats = GameConfig.troopStats(for: troop, level: lv)
                
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("\(troop.displayName) (Ур.\(lv)/\(troop.maxLevel))").font(.headline)
                        Spacer()
                        Text("В лагере: \(count) (\(troop.housingSpace) мест)")
                            .font(.subheadline.bold())
                    }
                    Text("HP: \(Int(stats.hp)) • DPS: \(Int(stats.dps)) • Казарма ур.\(troop.requiredBarracksLevel)+")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Нанять (\(Int(stats.trainCostElixir)) 🟣)") {
                            game.trainTroop(troop)
                        }
                        .buttonStyle(.borderedProminent)
                        
                        if lv < troop.maxLevel {
                            let nextCost = Int(stats.upgradeCostElixir)
                            Button("Апгрейд ур.\(lv + 1) (\(nextCost) 🟣)") {
                                game.upgradeTroop(troop)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .navigationTitle("Казарма (Мест: \(game.currentArmySpaceUsed)/\(game.maxArmyCapacity))")
            .toolbar { Button("Закрыть") { game.showBarracksSheet = false } }
        }
    }
    
    private var potionsSheet: some View {
        NavigationStack {
            List {
                Section("Зелья (TH1–6)") {
                    ForEach(PotionType.allCases) { potion in
                        let owned = game.saveData.potionInventory[potion] ?? 0
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(potion.displayName) • В запасе: \(owned)/\(potion.maxInventoryLimit)")
                                .font(.headline)
                            Text(potion == .builderPotion
                                 ? "Ускоряет стройку в 3.5× на 1.2 tHour (стакается)"
                                 : "Ускоряет добычу в 4× и увеличивает тик в 3× (×12) на 0.8 tHour")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            HStack {
                                Button("Купить (\(potion.crystalCost) 💎)") {
                                    game.buyPotion(potion)
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(owned >= potion.maxInventoryLimit)
                                
                                Button("Использовать") {
                                    game.usePotion(potion)
                                }
                                .buttonStyle(.bordered)
                                .disabled(owned == 0)
                            }
                        }
                    }
                }
                
                Section("Аренда зелий") {
                    ForEach(RentalPotionType.allCases) { rental in
                        let owned = game.activeRentedCount(of: rental)
                        let cd = game.rentalCooldownRemaining(of: rental)
                        let costLabel = rental == .meteor ? "\(Int(rental.rentCost)) 💎" : "\(Int(rental.rentCost)) 🟡"
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(rental.displayName) • Активно: \(owned)")
                                .font(.headline)
                            Text(rental == .meteor
                                 ? "Урон в бою: \(Int(GameConfig.meteorDamage(forTownHall: game.townHallLevel))) (TH\(game.townHallLevel)) • Истекает через 10 tMin"
                                 : "Даёт 3/5/9/15/25/100 💎 (55/27/9/5/3/1%) • Истекает через 3 tMin")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            HStack {
                                Button(cd <= 0 ? "Бесплатно" : String(format: "%.1f tMin", cd / GameConfig.secondsPerTMin)) {
                                    game.claimFreeRentalPotion(rental)
                                }
                                .buttonStyle(.bordered)
                                .disabled(cd > 0)
                                
                                Button("Арендовать (\(costLabel))") {
                                    game.rentPotion(rental)
                                }
                                .buttonStyle(.borderedProminent)
                                
                                if rental == .crystal && owned > 0 {
                                    Button("Открыть") {
                                        game.useCrystalPotion()
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.cyan)
                                }
                            }
                        }
                    }
                }
                
                Section("Сундук (Лутбокс)") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Сундук удачи • \(GameConfig.lootboxCrystalCost) 💎")
                            .font(.headline)
                        Text("55% ресурсы (15k/20💎) • 27% зелья • 9% ресурсы (300k/417💎) • 5% наборы зелий • 3% 1.15M • 1% джекпот")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Открыть сундук (\(GameConfig.lootboxCrystalCost) 💎)") {
                            game.openLootbox()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.purple)
                    }
                }
            }
            .navigationTitle("Зелья и Сундуки")
            .toolbar { Button("Закрыть") { game.showPotionsSheet = false } }
        }
    }
    
    private var exchangeSheet: some View {
        NavigationStack {
            List {
                Section("Покупка ресурсов (1 💎 = 100)") {
                    Button("Купить 500 Золота за 5 💎") { game.buyResourceWithCrystals(isGold: true, crystals: 5) }
                    Button("Купить 500 Эликсира за 5 💎") { game.buyResourceWithCrystals(isGold: false, crystals: 5) }
                }
                Section("Продажа излишков (500 = 1 💎)") {
                    Button("Продать 500 Золота за 1 💎") { game.sellSurplusResource(isGold: true, amount: 500) }
                    Button("Продать 500 Эликсира за 1 💎") { game.sellSurplusResource(isGold: false, amount: 500) }
                }
            }
            .navigationTitle("Обменник кристаллов")
            .toolbar { Button("Закрыть") { game.showExchangeSheet = false } }
        }
    }
    
    private func battleResultOverlay(summary: BattleSummary) -> some View {
        VStack(spacing: 16) {
            Text("Итоги атаки")
                .font(.largeTitle.bold())
            Text(String(repeating: "★", count: summary.stars) + String(repeating: "☆", count: 3 - summary.stars))
                .font(.system(size: 36))
                .foregroundStyle(.yellow)
            Text("Разрушено: \(summary.destructionPercent)%")
                .font(.title3.bold())
            HStack(spacing: 20) {
                Text("🟡 +\(Int(summary.goldLooted))")
                Text("🟣 +\(Int(summary.elixirLooted))")
            }
            .font(.headline)
            
            Button("Вернуться в деревню") {
                game.returnToVillageFromBattle()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(28)
        .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 24))
    }
}
