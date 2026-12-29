import SpriteKit
import SwiftUI

// MARK: - Машина состояний игры
enum GameState: Equatable {
    case villageIdle
    case villageEdit
    case battlePrep
    case battleActive
    case battleResult
}

// MARK: - Итоги боя
struct BattleSummary {
    let destructionPercent: Int
    let stars: Int
    let townHallDestroyed: Bool
    let goldLooted: Double
    let elixirLooted: Double
}

// MARK: - Боевые сущности (Runtime в сцене)
final class BattleBuildingEntity {
    let source: PlacedBuilding
    let stats: BuildingLevelStats
    var currentHP: Double
    let maxHP: Double
    var storedGold: Double
    var storedElixir: Double
    let initialGold: Double
    let initialElixir: Double
    let directLootGold: Double
    let directLootElixir: Double
    
    // Состояние атаки башен
    var attackCooldown: TimeInterval = 0
    var currentTargetID: UUID? = nil
    var focusTimer: TimeInterval = 0
    
    // Визуальные узлы
    let node: SKNode
    let hpFill: SKSpriteNode
    
    var isDestroyed: Bool { currentHP <= 0.001 }
    
    var centerGrid: CGPoint {
        let size = source.type.gridSize
        return CGPoint(
            x: Double(source.origin.x) + Double(size.width) / 2.0,
            y: Double(source.origin.y) + Double(size.height) / 2.0
        )
    }
    
    init(
        source: PlacedBuilding,
        stats: BuildingLevelStats,
        storedGold: Double,
        storedElixir: Double,
        directLootGold: Double = 0,
        directLootElixir: Double = 0,
        node: SKNode,
        hpFill: SKSpriteNode
    ) {
        self.source = source
        self.stats = stats
        self.currentHP = stats.hp
        self.maxHP = stats.hp
        self.storedGold = storedGold
        self.storedElixir = storedElixir
        self.initialGold = storedGold
        self.initialElixir = storedElixir
        self.directLootGold = directLootGold
        self.directLootElixir = directLootElixir
        self.node = node
        self.hpFill = hpFill
    }
}

final class BattleTroopEntity: Identifiable {
    let id = UUID()
    let type: TroopType
    let level: Int
    let stats: TroopLevelStats
    
    var positionGrid: CGPoint
    var currentHP: Double
    let maxHP: Double
    var attackCooldown: TimeInterval = 0
    var hasDashed: Bool = false
    var dashTrailCooldown: TimeInterval = 0
    
    // Кэш маршрута A* по сетке 42x42
    var cachedPath: [GridPoint] = []
    var cachedTargetID: UUID? = nil
    var pathRecalcCooldown: TimeInterval = 0
    
    // Тики проклятия от CURSeR (время срабатывания, доля снятия от текущего HP)
    var curseTicks: [(triggerIn: TimeInterval, percent: Double)] = []
    
    let rig: TroopVisualRig
    let node: SKNode
    let hpFill: SKSpriteNode
    
    var isDead: Bool { currentHP <= 0.001 }
    
    init(
        type: TroopType,
        level: Int,
        stats: TroopLevelStats,
        positionGrid: CGPoint,
        rig: TroopVisualRig
    ) {
        self.type = type
        self.level = level
        self.stats = stats
        self.positionGrid = positionGrid
        self.currentHP = stats.hp
        self.maxHP = stats.hp
        self.rig = rig
        self.node = rig.rootNode
        self.hpFill = rig.hpFill
    }
}

// MARK: - Делегат связи BaseScene -> GameController
@MainActor
protocol BaseSceneDelegate: AnyObject {
    func sceneDidSelectBuilding(_ building: PlacedBuilding?)
    func sceneDidHarvestResource(buildingID: UUID, type: BuildingType, amount: Double)
    func sceneDidMoveBuilding(buildingID: UUID, newOrigin: GridPoint)
    func sceneDidDeployTroop(_ type: TroopType) -> Bool
    func sceneDidConsumeMeteorPotion() -> Bool
    func sceneDidUpdateBattleHUD(timeRemaining: TimeInterval, destructionPercent: Int, stars: Int, goldLooted: Double, elixirLooted: Double)
    func sceneDidFinishBattle(summary: BattleSummary)
}

// MARK: - Основная SpriteKit-сцена
final class BaseScene: SKScene {
    // Пространственная модель: 42x42 (0 и 41 — буфер высадки, 1...40 — зона стройки)
    static let fullGridSize: Int = 42
    static let buildMin: Int = 1
    static let buildMax: Int = 40
    static let tileSize: CGFloat = 28.0
    
    weak var gameDelegate: BaseSceneDelegate?
    
    private let cameraNode = SKCameraNode()
    private let worldLayer = SKNode()
    private let gridLayer = SKNode()
    private let buildingsLayer = SKNode()
    private let unitsLayer = SKNode()
    private let effectsLayer = SKNode()
    private let previewLayer = SKNode()
    
    private var buildingNodes: [UUID: SKNode] = [:]
    private var progressBars: [UUID: SKSpriteNode] = [:]
    private var harvestBadges: [UUID: SKNode] = [:]
    
    // Состояние сцены
    private(set) var currentState: GameState = .villageIdle
    private var displayedBuildings: [PlacedBuilding] = []
    private var selectedBuildingID: UUID?
    private var draggingBuildingID: UUID?
    private var dragOffsetTiles: CGPoint = .zero
    
    // Состояние боя
    private var enemyBuildings: [BattleBuildingEntity] = []
    private var activeTroops: [BattleTroopEntity] = []
    private var selectedDeployTroop: TroopType = .infantry
    private var playerAlchemyLevel: Int = 0
    private var playerTownHallLevel: Int = 1
    private var isMeteorTargeting: Bool = false
    private var battleTimer: TimeInterval = 30.0
    private var battleGoldLooted: Double = 0
    private var battleElixirLooted: Double = 0
    private var lastUpdateTimestamp: TimeInterval = 0
    
    // Множители форсажа в затяжном бою (когда остаётся <= 100 сек)
    private var isBattleOverdriveActive: Bool {
        currentState == .battleActive && battleTimer <= GameConfig.battleOverdriveThresholdSec
    }
    
    private var battleAttackSpeedMultiplier: Double {
        isBattleOverdriveActive ? GameConfig.battleOverdriveAttackSpeedMultiplier : 1.0
    }
    
    private var battleMoveSpeedMultiplier: Double {
        isBattleOverdriveActive ? GameConfig.battleOverdriveMoveSpeedMultiplier : 1.0
    }
    
    // MARK: - Инициализация
    override func didMove(to view: SKView) {
        backgroundColor = UIColor(red: 0.24, green: 0.45, blue: 0.20, alpha: 1.0)
        
        if worldLayer.parent == nil {
            addChild(worldLayer)
            worldLayer.addChild(gridLayer)
            worldLayer.addChild(buildingsLayer)
            worldLayer.addChild(previewLayer)
            worldLayer.addChild(unitsLayer)
            worldLayer.addChild(effectsLayer)
            
            camera = cameraNode
            addChild(cameraNode)
            
            drawGrid()
            centerCameraOnVillage()
            setupGestures(in: view)
        }
    }
    
    // MARK: - Двухслойные координаты (Grid <-> Pixel)
    func gridToPoint(_ grid: GridPoint) -> CGPoint {
        CGPoint(
            x: CGFloat(grid.x) * Self.tileSize,
            y: CGFloat(grid.y) * Self.tileSize
        )
    }
    
    func gridFloatToPoint(_ grid: CGPoint) -> CGPoint {
        CGPoint(
            x: grid.x * Self.tileSize,
            y: grid.y * Self.tileSize
        )
    }
    
    func pointToGrid(_ point: CGPoint) -> GridPoint {
        GridPoint(
            x: Int(floor(point.x / Self.tileSize)),
            y: Int(floor(point.y / Self.tileSize))
        )
    }
    
    func pointToGridFloat(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: point.x / Self.tileSize,
            y: point.y / Self.tileSize
        )
    }
    
    // MARK: - Отрисовка сетки 42x42 и буферного периметра
    private func drawGrid() {
        gridLayer.removeAllChildren()
        let totalPx = CGFloat(Self.fullGridSize) * Self.tileSize
        
        // Внешний буфер 42x42 (зона высадки войск)
        let outerRect = SKShapeNode(rect: CGRect(x: 0, y: 0, width: totalPx, height: totalPx))
        outerRect.fillColor = UIColor(red: 0.36, green: 0.56, blue: 0.27, alpha: 1.0)
        outerRect.strokeColor = UIColor(red: 0.85, green: 0.30, blue: 0.25, alpha: 0.7)
        outerRect.lineWidth = 2.0
        gridLayer.addChild(outerRect)
        
        // Внутренняя строительная зона 40x40 (x, y in 1...40)
        let innerOrigin = CGFloat(Self.buildMin) * Self.tileSize
        let innerSize = CGFloat(Self.buildMax - Self.buildMin + 1) * Self.tileSize
        let innerRect = SKShapeNode(rect: CGRect(x: innerOrigin, y: innerOrigin, width: innerSize, height: innerSize))
        innerRect.fillColor = UIColor(red: 0.43, green: 0.67, blue: 0.32, alpha: 1.0)
        innerRect.strokeColor = UIColor.white.withAlphaComponent(0.35)
        innerRect.lineWidth = 1.5
        gridLayer.addChild(innerRect)
        
        // Линии сетки
        let path = CGMutablePath()
        for i in 0...Self.fullGridSize {
            let offset = CGFloat(i) * Self.tileSize
            path.move(to: CGPoint(x: offset, y: 0))
            path.addLine(to: CGPoint(x: offset, y: totalPx))
            path.move(to: CGPoint(x: 0, y: offset))
            path.addLine(to: CGPoint(x: totalPx, y: offset))
        }
        let lines = SKShapeNode(path: path)
        lines.strokeColor = UIColor.black.withAlphaComponent(0.10)
        lines.lineWidth = 0.75
        gridLayer.addChild(lines)
    }
    
    func centerCameraOnVillage() {
        let mid = CGFloat(Self.fullGridSize) * Self.tileSize * 0.5
        cameraNode.position = CGPoint(x: mid, y: mid)
        cameraNode.setScale(1.15)
    }
    
    // MARK: - Камера (Пинч + Панорамирование)
    private func setupGestures(in view: SKView) {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 2
        view.addGestureRecognizer(pan)
        
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        view.addGestureRecognizer(pinch)
    }
    
    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let view = self.view else { return }
        let translation = gesture.translation(in: view)
        
        // В режиме редактирования, если перетаскиваем здание — двигаем здание, а не камеру
        if currentState == .villageEdit, let dragID = draggingBuildingID {
            let viewLoc = gesture.location(in: view)
            let sceneLoc = convertPoint(fromView: viewLoc)
            updateBuildingDrag(buildingID: dragID, sceneLocation: sceneLoc)
            if gesture.state == .ended || gesture.state == .cancelled {
                finishBuildingDrag(buildingID: dragID)
            }
            return
        }
        
        let scale = cameraNode.xScale
        cameraNode.position.x -= translation.x * scale
        cameraNode.position.y += translation.y * scale
        clampCamera()
        gesture.setTranslation(.zero, in: view)
    }
    
    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        guard gesture.state == .changed else { return }
        let newScale = max(0.45, min(2.4, cameraNode.xScale / gesture.scale))
        cameraNode.setScale(newScale)
        clampCamera()
        gesture.scale = 1.0
    }
    
    private func clampCamera() {
        let total = CGFloat(Self.fullGridSize) * Self.tileSize
        cameraNode.position.x = max(0, min(total, cameraNode.position.x))
        cameraNode.position.y = max(0, min(total, cameraNode.position.y))
    }
    
    // MARK: - Синхронизация состояния деревни
    func renderVillage(buildings: [PlacedBuilding], state: GameState, selectedID: UUID?) {
        self.currentState = state
        self.displayedBuildings = buildings
        self.selectedBuildingID = selectedID
        
        if state == .villageIdle || state == .villageEdit {
            unitsLayer.removeAllChildren()
            effectsLayer.removeAllChildren()
            enemyBuildings.removeAll()
            activeTroops.removeAll()
            rebuildVillageNodes()
        }
    }
    
    private func rebuildVillageNodes() {
        buildingsLayer.removeAllChildren()
        buildingNodes.removeAll()
        progressBars.removeAll()
        harvestBadges.removeAll()
        previewLayer.removeAllChildren()
        
        for b in displayedBuildings {
            let node = makeBuildingNode(for: b, isSelected: b.id == selectedBuildingID)
            buildingsLayer.addChild(node)
            buildingNodes[b.id] = node
        }
    }
    
    private func makeBuildingNode(for b: PlacedBuilding, isSelected: Bool) -> SKNode {
        let size = b.type.gridSize
        let widthPx = CGFloat(size.width) * Self.tileSize
        let heightPx = CGFloat(size.height) * Self.tileSize
        let originPx = gridToPoint(b.origin)
        
        let container = SKNode()
        container.position = originPx
        container.name = b.id.uuidString
        
        let body = SKShapeNode(rect: CGRect(x: 1, y: 1, width: widthPx - 2, height: heightPx - 2), cornerRadius: b.type == .wall ? 3 : 6)
        body.fillColor = color(for: b.type)
        body.strokeColor = isSelected ? .yellow : UIColor.black.withAlphaComponent(0.55)
        body.lineWidth = isSelected ? 3.0 : 1.5
        container.addChild(body)
        
        if b.type != .wall {
            let title = SKLabelNode(fontNamed: "AvenirNext-Bold")
            title.text = shortLabel(for: b.type)
            title.fontSize = size.width >= 4 ? 13 : 10
            title.fontColor = .white
            title.verticalAlignmentMode = .center
            title.position = CGPoint(x: widthPx * 0.5, y: heightPx * 0.56)
            container.addChild(title)
            
            let lvl = SKLabelNode(fontNamed: "AvenirNext-DemiBold")
            lvl.text = "Ур.\(b.level)"
            lvl.fontSize = 9
            lvl.fontColor = UIColor.white.withAlphaComponent(0.9)
            lvl.verticalAlignmentMode = .center
            lvl.position = CGPoint(x: widthPx * 0.5, y: heightPx * 0.30)
            container.addChild(lvl)
        }
        
        // Прогресс-бар стройки/улучшения
        if b.isUnderConstruction {
            let barBg = SKSpriteNode(color: UIColor.black.withAlphaComponent(0.75), size: CGSize(width: widthPx - 6, height: 6))
            barBg.anchorPoint = CGPoint(x: 0, y: 0.5)
            barBg.position = CGPoint(x: 3, y: heightPx - 6)
            container.addChild(barBg)
            
            let barFill = SKSpriteNode(color: .systemOrange, size: CGSize(width: widthPx - 8, height: 4))
            barFill.anchorPoint = CGPoint(x: 0, y: 0.5)
            barFill.position = CGPoint(x: 4, y: heightPx - 6)
            container.addChild(barFill)
            progressBars[b.id] = barFill
        }
        
        // Значок сбора ресурсов над шахтами/сборщиками
        if b.type.isCollector && b.storedResource >= 10 && !b.isInitialConstruction {
            let badge = SKShapeNode(circleOfRadius: 11)
            badge.fillColor = b.type == .goldMine ? .systemYellow : .systemPurple
            badge.strokeColor = .white
            badge.lineWidth = 1.5
            badge.position = CGPoint(x: widthPx * 0.5, y: heightPx + 8)
            
            let icon = SKLabelNode(fontNamed: "AvenirNext-Bold")
            icon.text = b.type == .goldMine ? "G" : "E"
            icon.fontSize = 11
            icon.fontColor = b.type == .goldMine ? .black : .white
            icon.verticalAlignmentMode = .center
            badge.addChild(icon)
            
            container.addChild(badge)
            harvestBadges[b.id] = badge
        }
        
        return container
    }
    
    // MARK: - Проверка коллизий при расстановке/перетаскивании
    func canPlace(type: BuildingType, at origin: GridPoint, ignoring buildingID: UUID?, in buildings: [PlacedBuilding]) -> Bool {
        let size = type.gridSize
        guard origin.x >= Self.buildMin,
              origin.y >= Self.buildMin,
              origin.x + size.width - 1 <= Self.buildMax,
              origin.y + size.height - 1 <= Self.buildMax else {
            return false
        }
        
        let rectA = CGRect(x: origin.x, y: origin.y, width: size.width, height: size.height)
        for other in buildings {
            if other.id == buildingID { continue }
            let oSize = other.type.gridSize
            let rectB = CGRect(x: other.origin.x, y: other.origin.y, width: oSize.width, height: oSize.height)
            if rectA.intersects(rectB) {
                return false
            }
        }
        return true
    }
    
    private func updateBuildingDrag(buildingID: UUID, sceneLocation: CGPoint) {
        guard let idx = displayedBuildings.firstIndex(where: { $0.id == buildingID }),
              let node = buildingNodes[buildingID] else { return }
        
        let building = displayedBuildings[idx]
        let gridFloat = pointToGridFloat(sceneLocation)
        let candidate = GridPoint(
            x: Int(round(gridFloat.x - dragOffsetTiles.x)),
            y: Int(round(gridFloat.y - dragOffsetTiles.y))
        )
        
        node.position = gridToPoint(candidate)
        
        previewLayer.removeAllChildren()
        let valid = canPlace(type: building.type, at: candidate, ignoring: buildingID, in: displayedBuildings)
        let size = building.type.gridSize
        let highlight = SKShapeNode(rect: CGRect(
            x: CGFloat(candidate.x) * Self.tileSize,
            y: CGFloat(candidate.y) * Self.tileSize,
            width: CGFloat(size.width) * Self.tileSize,
            height: CGFloat(size.height) * Self.tileSize
        ))
        highlight.fillColor = (valid ? UIColor.systemGreen : UIColor.systemRed).withAlphaComponent(0.35)
        highlight.strokeColor = valid ? .systemGreen : .systemRed
        highlight.lineWidth = 2.0
        previewLayer.addChild(highlight)
    }
    
    private func finishBuildingDrag(buildingID: UUID) {
        defer {
            draggingBuildingID = nil
            previewLayer.removeAllChildren()
        }
        guard let idx = displayedBuildings.firstIndex(where: { $0.id == buildingID }),
              let node = buildingNodes[buildingID] else { return }
        
        let building = displayedBuildings[idx]
        let candidate = pointToGrid(CGPoint(x: node.position.x + 2, y: node.position.y + 2))
        if canPlace(type: building.type, at: candidate, ignoring: buildingID, in: displayedBuildings) {
            displayedBuildings[idx].origin = candidate
            gameDelegate?.sceneDidMoveBuilding(buildingID: buildingID, newOrigin: candidate)
        } else {
            node.position = gridToPoint(building.origin)
        }
    }
    
    // MARK: - Запуск разведки и боя
    func enterBattle(enemyLayout: [PlacedBuilding], playerAlchemyLevel: Int, playerTownHallLevel: Int = 1, defaultTroop: TroopType) {
        self.currentState = .battlePrep
        self.playerAlchemyLevel = playerAlchemyLevel
        self.playerTownHallLevel = max(1, min(6, playerTownHallLevel))
        self.selectedDeployTroop = defaultTroop
        self.isMeteorTargeting = false
        self.battleTimer = 30.0
        self.battleGoldLooted = 0
        self.battleElixirLooted = 0
        
        buildingsLayer.removeAllChildren()
        unitsLayer.removeAllChildren()
        effectsLayer.removeAllChildren()
        previewLayer.removeAllChildren()
        enemyBuildings.removeAll()
        activeTroops.removeAll()
        
        for b in enemyLayout {
            let stats = GameConfig.stats(for: b.type, level: b.level)
            var gold = 0.0
            var elixir = 0.0
            var directGold = 0.0
            var directElixir = 0.0
            
            if b.type == .goldMine || b.type == .goldStorage {
                gold = b.storedResource
            } else if b.type == .elixirCollector || b.type == .elixirStorage {
                elixir = b.storedResource
            } else {
                if b.type == .townHall {
                    // Сохраняем признак наличия ресурса для приоритета КРАМПуСа
                    gold = b.storedResource * 0.5
                    elixir = b.storedResource * 0.5
                }
                let hpLootPct = GameConfig.lootPercentOfHP(for: b.type, level: b.level)
                if hpLootPct > 0 {
                    let totalHpLoot = stats.hp * hpLootPct
                    directGold = totalHpLoot * 0.5
                    directElixir = totalHpLoot * 0.5
                }
            }
            
            let (node, hpFill) = makeBattleBuildingNode(for: b)
            buildingsLayer.addChild(node)
            let entity = BattleBuildingEntity(
                source: b,
                stats: stats,
                storedGold: gold,
                storedElixir: elixir,
                directLootGold: directGold,
                directLootElixir: directElixir,
                node: node,
                hpFill: hpFill
            )
            enemyBuildings.append(entity)
        }
        
        centerCameraOnVillage()
        notifyBattleHUD()
    }
    
    func setSelectedDeployTroop(_ troop: TroopType) {
        self.selectedDeployTroop = troop
        self.isMeteorTargeting = false
    }
    
    func setMeteorTargeting(_ active: Bool) {
        self.isMeteorTargeting = active
    }
    
    func surrenderBattle() {
        guard currentState == .battlePrep || currentState == .battleActive else { return }
        isMeteorTargeting = false
        finishBattleNow()
    }
    
    private func makeBattleBuildingNode(for b: PlacedBuilding) -> (SKNode, SKSpriteNode) {
        let size = b.type.gridSize
        let widthPx = CGFloat(size.width) * Self.tileSize
        let heightPx = CGFloat(size.height) * Self.tileSize
        
        let container = SKNode()
        container.position = gridToPoint(b.origin)
        
        let body = SKShapeNode(rect: CGRect(x: 1, y: 1, width: widthPx - 2, height: heightPx - 2), cornerRadius: b.type == .wall ? 3 : 6)
        body.fillColor = color(for: b.type)
        body.strokeColor = UIColor.systemRed.withAlphaComponent(0.7)
        body.lineWidth = 1.5
        container.addChild(body)
        
        if b.type != .wall {
            let label = SKLabelNode(fontNamed: "AvenirNext-Bold")
            label.text = "\(shortLabel(for: b.type)) \(b.level)"
            label.fontSize = 9
            label.fontColor = .white
            label.verticalAlignmentMode = .center
            label.position = CGPoint(x: widthPx * 0.5, y: heightPx * 0.5)
            container.addChild(label)
        }
        
        let hpBg = SKSpriteNode(color: .black, size: CGSize(width: widthPx - 4, height: 4))
        hpBg.anchorPoint = CGPoint(x: 0, y: 0.5)
        hpBg.position = CGPoint(x: 2, y: heightPx + 3)
        hpBg.isHidden = true
        container.addChild(hpBg)
        
        let hpFill = SKSpriteNode(color: .systemGreen, size: CGSize(width: widthPx - 4, height: 4))
        hpFill.anchorPoint = CGPoint(x: 0, y: 0.5)
        hpFill.position = CGPoint(x: 2, y: heightPx + 3)
        hpFill.isHidden = true
        container.addChild(hpFill)
        
        return (container, hpFill)
    }
    
    // MARK: - Обработка касаний (Деревня / Редактор / Высадка войск в бою)
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let location = touch.location(in: worldLayer)
        let tappedGrid = pointToGrid(location)
        
        switch currentState {
        case .villageIdle:
            if let building = building(at: tappedGrid) {
                selectedBuildingID = building.id
                rebuildVillageNodes()
                gameDelegate?.sceneDidSelectBuilding(building)
            } else {
                selectedBuildingID = nil
                rebuildVillageNodes()
                gameDelegate?.sceneDidSelectBuilding(nil)
            }
            
        case .villageEdit:
            if let building = building(at: tappedGrid) {
                selectedBuildingID = building.id
                draggingBuildingID = building.id
                let gridFloat = pointToGridFloat(location)
                dragOffsetTiles = CGPoint(
                    x: gridFloat.x - CGFloat(building.origin.x),
                    y: gridFloat.y - CGFloat(building.origin.y)
                )
                rebuildVillageNodes()
                gameDelegate?.sceneDidSelectBuilding(building)
            }
            
        case .battlePrep, .battleActive:
            attemptDeployTroop(at: tappedGrid)
            
        case .battleResult:
            break
        }
    }
    
    private func building(at point: GridPoint) -> PlacedBuilding? {
        for b in displayedBuildings.reversed() {
            let size = b.type.gridSize
            if point.x >= b.origin.x && point.x < b.origin.x + size.width &&
                point.y >= b.origin.y && point.y < b.origin.y + size.height {
                return b
            }
        }
        return nil
    }
    
    // Высадка воина в буферной зоне или свободной клетке вокруг базы (либо сброс Метеоритного зелья)
    private func attemptDeployTroop(at grid: GridPoint) {
        let clampedX = max(0, min(Self.fullGridSize - 1, grid.x))
        let clampedY = max(0, min(Self.fullGridSize - 1, grid.y))
        
        if isMeteorTargeting {
            castMeteor(at: GridPoint(x: clampedX, y: clampedY))
            return
        }
        
        let isBuffer = (clampedX == 0 || clampedX == Self.fullGridSize - 1 || clampedY == 0 || clampedY == Self.fullGridSize - 1)
        let occupied = enemyBuildings.contains { entity in
            guard !entity.isDestroyed else { return false }
            let sz = entity.source.type.gridSize
            return clampedX >= entity.source.origin.x && clampedX < entity.source.origin.x + sz.width &&
            clampedY >= entity.source.origin.y && clampedY < entity.source.origin.y + sz.height
        }
        
        let spawnPoint: GridPoint
        if isBuffer || !occupied {
            spawnPoint = GridPoint(x: clampedX, y: clampedY)
        } else {
            let dists = [
                (clampedX, GridPoint(x: 0, y: clampedY)),
                (Self.fullGridSize - 1 - clampedX, GridPoint(x: Self.fullGridSize - 1, y: clampedY)),
                (clampedY, GridPoint(x: clampedX, y: 0)),
                (Self.fullGridSize - 1 - clampedY, GridPoint(x: clampedX, y: Self.fullGridSize - 1))
            ]
            spawnPoint = dists.min(by: { $0.0 < $1.0 })?.1 ?? GridPoint(x: 0, y: 0)
        }
        
        guard gameDelegate?.sceneDidDeployTroop(selectedDeployTroop) == true else { return }
        
        if currentState == .battlePrep {
            currentState = .battleActive
            battleTimer = 180.0 // 3 минуты активного боя
        }
        
        spawnTroopEntity(type: selectedDeployTroop, at: spawnPoint)
    }
    
    private func castMeteor(at grid: GridPoint) {
        isMeteorTargeting = false
        guard gameDelegate?.sceneDidConsumeMeteorPotion() == true else { return }
        
        if currentState == .battlePrep {
            currentState = .battleActive
            battleTimer = 180.0
        }
        
        let centerGrid = CGPoint(x: Double(grid.x) + 0.5, y: Double(grid.y) + 0.5)
        let centerPx = gridFloatToPoint(centerGrid)
        let radiusTiles = GameConfig.meteorSplashRadiusTiles
        let radiusPx = CGFloat(radiusTiles) * Self.tileSize
        let dmg = GameConfig.meteorDamage(forTownHall: playerTownHallLevel)
        
        TroopVisualRig.spawnMeteorImpactEffect(at: centerPx, radiusPx: radiusPx, on: effectsLayer)
        
        let impactDelay = SKAction.sequence([
            .wait(forDuration: 0.28),
            .run { [weak self] in
                guard let self else { return }
                self.playMicroCameraShake(amplitude: 7.0, duration: 0.22)
                for b in self.enemyBuildings where !b.isDestroyed {
                    if self.distanceToBuildingEdge(from: centerGrid, building: b) <= radiusTiles {
                        self.applyDamageToBuilding(b, damage: dmg, attacker: nil)
                    }
                }
            }
        ])
        run(impactDelay)
    }
    
    private func spawnTroopEntity(type: TroopType, at grid: GridPoint) {
        let level = troopSpawnLevelProvider?(type) ?? 1
        let stats = GameConfig.troopStats(for: type, level: level)
        
        let rig = TroopVisualRig(type: type, level: level, alchemyLevel: playerAlchemyLevel)
        let posPx = CGPoint(x: (CGFloat(grid.x) + 0.5) * Self.tileSize, y: (CGFloat(grid.y) + 0.5) * Self.tileSize)
        rig.rootNode.position = posPx
        rig.rootNode.setScale(0.25)
        rig.rootNode.run(.sequence([
            .scale(to: 1.12, duration: 0.12),
            .scale(to: 1.0, duration: 0.08)
        ]))
        unitsLayer.addChild(rig.rootNode)
        
        let entity = BattleTroopEntity(
            type: type,
            level: level,
            stats: stats,
            positionGrid: CGPoint(x: Double(grid.x) + 0.5, y: Double(grid.y) + 0.5),
            rig: rig
        )
        activeTroops.append(entity)
    }
    
    var troopSpawnLevelProvider: ((TroopType) -> Int)?
    
    // MARK: - Главный игровой цикл (update)
    override func update(_ currentTime: TimeInterval) {
        let dt: TimeInterval
        if lastUpdateTimestamp == 0 {
            dt = 0
        } else {
            dt = min(0.1, currentTime - lastUpdateTimestamp)
        }
        lastUpdateTimestamp = currentTime
        guard dt > 0 else { return }
        
        switch currentState {
        case .villageIdle, .villageEdit:
            updateVillageProgressBars()
            
        case .battlePrep:
            battleTimer -= dt
            if battleTimer <= 0 {
                currentState = .battleActive
                battleTimer = 180.0
            }
            notifyBattleHUD()
            
        case .battleActive:
            battleTimer -= dt
            stepBattleSimulation(dt: dt)
            notifyBattleHUD()
            
            let allBuildingsGone = enemyBuildings.filter { $0.source.type != .wall && !$0.isDestroyed }.isEmpty
            let noTroopsLeft = activeTroops.isEmpty && (hasRemainingTroopsProvider?() == false)
            if battleTimer <= 0 || allBuildingsGone || noTroopsLeft {
                finishBattleNow()
            }
            
        case .battleResult:
            break
        }
    }
    
    var hasRemainingTroopsProvider: (() -> Bool)?
    
    private func updateVillageProgressBars() {
        let now = Date()
        for b in displayedBuildings where b.isUnderConstruction {
            guard let end = b.constructionEndTime,
                  let bar = progressBars[b.id],
                  b.constructionTotalDuration > 0 else { continue }
            let remaining = max(0, end.timeIntervalSince(now))
            let progress = max(0.05, min(1.0, 1.0 - (remaining / b.constructionTotalDuration)))
            let fullWidth = CGFloat(b.type.gridSize.width) * Self.tileSize - 8
            bar.size.width = fullWidth * CGFloat(progress)
        }
    }
    
    // MARK: - Симуляция боя (ИИ войск с A*, таран 3x3 ударника, форсаж <= 100с, башни, CURSeR, кража КРАМПуСа)
    private func stepBattleSimulation(dt: TimeInterval) {
        let atkSpeedMult = battleAttackSpeedMultiplier
        
        // 1. Обработка тиков проклятия CURSeR на войсках
        for troop in activeTroops where !troop.isDead {
            var remainingTicks: [(triggerIn: TimeInterval, percent: Double)] = []
            for tick in troop.curseTicks {
                let nextTime = tick.triggerIn - dt
                if nextTime <= 0 {
                    let curseDmg = troop.currentHP * tick.percent
                    applyDamageToTroop(troop, damage: curseDmg)
                    TroopVisualRig.spawnShockwave(
                        at: gridFloatToPoint(troop.positionGrid),
                        radius: 14,
                        color: .systemPurple,
                        lineWidth: 1.8,
                        on: effectsLayer
                    )
                } else {
                    remainingTicks.append((triggerIn: nextTime, percent: tick.percent))
                }
            }
            troop.curseTicks = remainingTicks
            troop.rig.setCursed(!troop.curseTicks.isEmpty)
        }
        
        // 2. Действия войск (и героев при их добавлении)
        for troop in activeTroops where !troop.isDead {
            troop.attackCooldown = max(0, troop.attackCooldown - dt * atkSpeedMult)
            troop.pathRecalcCooldown = max(0, troop.pathRecalcCooldown - dt)
            
            guard let primaryTarget = selectTarget(for: troop) else {
                troop.rig.setWalking(false, isDashing: false)
                continue
            }
            
            // Единый эффективный радиус ближнего контакта (0.85 перекрывает соседнюю и диагональную клетку)
            let effectiveRange = max(0.85, troop.stats.rangeTiles)
            
            // Если юнит уже в радиусе атаки своей основной цели (включая ближайшую стену для Ускоренного-ударника)
            let directDist = distanceToBuildingEdge(from: troop.positionGrid, building: primaryTarget)
            if directDist <= effectiveRange {
                troop.rig.setWalking(false, isDashing: false)
                troop.rig.face(towardX: CGFloat(primaryTarget.centerGrid.x - troop.positionGrid.x))
                if troop.attackCooldown <= 0 {
                    performTroopAttack(troop: troop, target: primaryTarget)
                }
                continue
            }
            
            // Строим/обновляем взвешенный маршрут A* к ближайшей атакуемой клетке периметра цели
            let startCell = GridPoint(
                x: max(0, min(Self.fullGridSize - 1, Int(floor(troop.positionGrid.x)))),
                y: max(0, min(Self.fullGridSize - 1, Int(floor(troop.positionGrid.y))))
            )
            
            if troop.cachedTargetID != primaryTarget.source.id || troop.cachedPath.isEmpty || troop.pathRecalcCooldown <= 0 {
                troop.cachedTargetID = primaryTarget.source.id
                troop.cachedPath = findGridPath(from: startCell, to: primaryTarget, rangeTiles: effectiveRange)
                troop.pathRecalcCooldown = 0.25
            }
            
            // Отбрасываем уже пройденную текущую клетку
            while let first = troop.cachedPath.first, first == startCell, troop.cachedPath.count > 1 {
                troop.cachedPath.removeFirst()
            }
            
            let isDashing = (!troop.hasDashed && troop.stats.dashSpeedTilesPerSec != nil)
            let baseSpeed = isDashing
            ? (troop.stats.dashSpeedTilesPerSec ?? troop.stats.moveSpeedTilesPerSec)
            : troop.stats.moveSpeedTilesPerSec
            let speed = baseSpeed * battleMoveSpeedMultiplier
            
            if let nextCell = troop.cachedPath.first {
                // Если на следующей клетке маршрута стоит живая стена — останавливаемся перед ней и пробиваем
                if let blockingWall = aliveWall(at: nextCell) {
                    let wallDist = distanceToBuildingEdge(from: troop.positionGrid, building: blockingWall)
                    if wallDist <= effectiveRange {
                        troop.rig.setWalking(false, isDashing: false)
                        troop.rig.face(towardX: CGFloat(blockingWall.centerGrid.x - troop.positionGrid.x))
                        if troop.attackCooldown <= 0 {
                            performTroopAttack(troop: troop, target: blockingWall)
                        }
                    } else {
                        moveTroop(troop, toward: blockingWall.centerGrid, speed: speed, dt: dt, isDashing: isDashing)
                    }
                } else {
                    let waypoint = CGPoint(x: Double(nextCell.x) + 0.5, y: Double(nextCell.y) + 0.5)
                    moveTroop(troop, toward: waypoint, speed: speed, dt: dt, isDashing: isDashing)
                }
            } else {
                moveTroop(troop, toward: closestPointOnBuildingEdge(from: troop.positionGrid, building: primaryTarget), speed: speed, dt: dt, isDashing: isDashing)
            }
        }
        
        // 3. Действия оборонительных башен (Пушка, Арбалет xBow, CURSeR)
        for building in enemyBuildings where !building.isDestroyed && building.source.type.isDefense {
            building.attackCooldown = max(0, building.attackCooldown - dt * atkSpeedMult)
            guard let range = building.stats.attackRangeTiles else { continue }
            
            let targetTroop = activeTroops
                .filter { !$0.isDead && hypot($0.positionGrid.x - building.centerGrid.x, $0.positionGrid.y - building.centerGrid.y) <= range }
                .min {
                    hypot($0.positionGrid.x - building.centerGrid.x, $0.positionGrid.y - building.centerGrid.y) <
                        hypot($1.positionGrid.x - building.centerGrid.x, $1.positionGrid.y - building.centerGrid.y)
                }
            
            guard let target = targetTroop else {
                building.currentTargetID = nil
                building.focusTimer = 0
                continue
            }
            
            if building.source.type == .xBow {
                if building.currentTargetID == target.id {
                    building.focusTimer += dt * atkSpeedMult
                } else {
                    building.currentTargetID = target.id
                    building.focusTimer = 0
                }
            }
            
            if building.attackCooldown <= 0 {
                performDefenseAttack(building: building, target: target)
            }
        }
        
        // 4. Запускаем анимацию гибели для погибших юнитов и исключаем их из симуляции
        for dead in activeTroops where dead.isDead {
            dead.rig.playDeathAnimation(on: effectsLayer)
        }
        activeTroops.removeAll { $0.isDead }
    }
    
    private func selectTarget(for troop: BattleTroopEntity) -> BattleBuildingEntity? {
        // Ускоренный-ударник при установке первым делом бежит к ближайшей живой стенке, чтобы пробить брешь 3x3
        if troop.type == .speedStriker && !troop.hasDashed {
            let aliveWalls = enemyBuildings.filter { !$0.isDestroyed && $0.source.type == .wall }
            if !aliveWalls.isEmpty {
                return aliveWalls.min {
                    distanceToBuildingEdge(from: troop.positionGrid, building: $0) <
                        distanceToBuildingEdge(from: troop.positionGrid, building: $1)
                }
            }
        }
        
        let nonWalls = enemyBuildings.filter { !$0.isDestroyed && $0.source.type != .wall }
        guard !nonWalls.isEmpty else { return nil }
        
        let preferred: [BattleBuildingEntity]
        switch troop.type.priority {
        case .defenses:
            let defs = nonWalls.filter { $0.source.type.isDefense }
            preferred = defs.isEmpty ? nonWalls : defs
        case .storage:
            let loot = nonWalls.filter { $0.source.type.isLootable && ($0.storedGold > 0 || $0.storedElixir > 0) }
            preferred = loot.isEmpty ? nonWalls : loot
        case .any:
            preferred = nonWalls
        }
        
        return preferred.min {
            distanceToBuildingEdge(from: troop.positionGrid, building: $0) <
                distanceToBuildingEdge(from: troop.positionGrid, building: $1)
        }
    }
    
    private func aliveWall(at cell: GridPoint) -> BattleBuildingEntity? {
        enemyBuildings.first {
            !$0.isDestroyed && $0.source.type == .wall && $0.source.origin == cell
        }
    }
    
    private func closestPointOnBuildingEdge(from p: CGPoint, building: BattleBuildingEntity) -> CGPoint {
        let minX = Double(building.source.origin.x)
        let minY = Double(building.source.origin.y)
        let maxX = minX + Double(building.source.type.gridSize.width)
        let maxY = minY + Double(building.source.type.gridSize.height)
        return CGPoint(
            x: max(minX, min(maxX, p.x)),
            y: max(minY, min(maxY, p.y))
        )
    }
    
    private func distanceToBuildingEdge(from p: CGPoint, building: BattleBuildingEntity) -> Double {
        let edge = closestPointOnBuildingEdge(from: p, building: building)
        return hypot(p.x - edge.x, p.y - edge.y)
    }
    
    // MARK: - Взвешенный поиск пути A* по сетке 42x42 (обход открытых стен, пробой 1 клетки при глухой коробке)
    private func findGridPath(from start: GridPoint, to target: BattleBuildingEntity, rangeTiles: Double) -> [GridPoint] {
        let n = Self.fullGridSize
        let total = n * n
        
        // Карта стоимости клеток: 1.0 = пусто, 14+ = стена, 50 = другое живое здание
        var cellCost = [Double](repeating: 1.0, count: total)
        var wallPresent = [Bool](repeating: false, count: total)
        
        for b in enemyBuildings where !b.isDestroyed {
            if b.source.id == target.source.id { continue }
            let sz = b.source.type.gridSize
            let cost: Double = (b.source.type == .wall) ? (14.0 + b.currentHP / 60.0) : 50.0
            for dy in 0..<sz.height {
                for dx in 0..<sz.width {
                    let gx = b.source.origin.x + dx
                    let gy = b.source.origin.y + dy
                    if gx >= 0 && gx < n && gy >= 0 && gy < n {
                        let idx = gy * n + gx
                        cellCost[idx] = cost
                        if b.source.type == .wall {
                            wallPresent[idx] = true
                        }
                    }
                }
            }
        }
        
        // Целевые клетки: все клетки вокруг периметра цели на расстоянии <= rangeTiles
        var isGoal = [Bool](repeating: false, count: total)
        let reach = max(0.85, rangeTiles)
        let minX = max(0, target.source.origin.x - Int(ceil(reach)) - 1)
        let maxX = min(n - 1, target.source.origin.x + target.source.type.gridSize.width + Int(ceil(reach)))
        let minY = max(0, target.source.origin.y - Int(ceil(reach)) - 1)
        let maxY = min(n - 1, target.source.origin.y + target.source.type.gridSize.height + Int(ceil(reach)))
        
        var hasAnyGoal = false
        for gy in minY...maxY {
            for gx in minX...maxX {
                let center = CGPoint(x: Double(gx) + 0.5, y: Double(gy) + 0.5)
                if distanceToBuildingEdge(from: center, building: target) <= reach {
                    isGoal[gy * n + gx] = true
                    hasAnyGoal = true
                }
            }
        }
        if !hasAnyGoal { return [] }
        
        let startIdx = start.y * n + start.x
        if isGoal[startIdx] { return [start] }
        
        var gScore = [Double](repeating: .infinity, count: total)
        var cameFrom = [Int](repeating: -1, count: total)
        var closed = [Bool](repeating: false, count: total)
        
        gScore[startIdx] = 0
        var open: [(idx: Int, f: Double)] = [(startIdx, hypot(Double(start.x) - target.centerGrid.x, Double(start.y) - target.centerGrid.y))]
        
        let dirs: [(Int, Int, Double)] = [
            (-1, 0, 1.0), (1, 0, 1.0), (0, -1, 1.0), (0, 1, 1.0),
            (-1, -1, 1.414), (-1, 1, 1.414), (1, -1, 1.414), (1, 1, 1.414)
        ]
        
        while !open.isEmpty {
            var bestPos = 0
            for i in 1..<open.count where open[i].f < open[bestPos].f {
                bestPos = i
            }
            let current = open.remove(at: bestPos).idx
            if closed[current] { continue }
            closed[current] = true
            
            if isGoal[current] {
                var path: [GridPoint] = []
                var cur = current
                while cur != -1 {
                    path.append(GridPoint(x: cur % n, y: cur / n))
                    if cur == startIdx { break }
                    cur = cameFrom[cur]
                }
                return path.reversed()
            }
            
            let cx = current % n
            let cy = current / n
            
            for (dx, dy, stepLen) in dirs {
                let nx = cx + dx
                let ny = cy + dy
                if nx < 0 || nx >= n || ny < 0 || ny >= n { continue }
                let nIdx = ny * n + nx
                if closed[nIdx] { continue }
                
                // Запрещаем срезать угол по диагонали между двумя стенами
                if dx != 0 && dy != 0 {
                    let side1 = cy * n + nx
                    let side2 = ny * n + cx
                    if wallPresent[side1] && wallPresent[side2] { continue }
                }
                
                let tentativeG = gScore[current] + cellCost[nIdx] * stepLen
                if tentativeG < gScore[nIdx] {
                    gScore[nIdx] = tentativeG
                    cameFrom[nIdx] = current
                    let h = hypot(Double(nx) + 0.5 - target.centerGrid.x, Double(ny) + 0.5 - target.centerGrid.y)
                    open.append((nIdx, tentativeG + h))
                }
            }
        }
        return []
    }
    
    private func moveTroop(_ troop: BattleTroopEntity, toward target: CGPoint, speed: Double, dt: TimeInterval, isDashing: Bool = false) {
        let dx = target.x - troop.positionGrid.x
        let dy = target.y - troop.positionGrid.y
        let dist = hypot(dx, dy)
        guard dist > 0.01 else {
            troop.rig.setWalking(false, isDashing: false)
            return
        }
        
        troop.rig.face(towardX: CGFloat(dx))
        troop.rig.setWalking(true, isDashing: isDashing)
        
        if isDashing {
            troop.dashTrailCooldown -= dt
            if troop.dashTrailCooldown <= 0 {
                troop.dashTrailCooldown = 0.06
                troop.rig.spawnDashTrail(on: effectsLayer)
            }
        }
        
        let step = min(dist, speed * dt)
        troop.positionGrid.x += (dx / dist) * step
        troop.positionGrid.y += (dy / dist) * step
        troop.node.position = gridFloatToPoint(troop.positionGrid)
    }
    
    private func performTroopAttack(troop: BattleTroopEntity, target: BattleBuildingEntity) {
        var interval = troop.stats.attackIntervalSec
        var dmg = troop.stats.damage
        let isDashStrike = (troop.type == .speedStriker && !troop.hasDashed)
        
        switch troop.type {
        case .infantry:
            interval = GameConfig.infantryAttackInterval(alchemyLevel: playerAlchemyLevel)
            if target.source.type.isDefense {
                dmg *= GameConfig.infantryDefenseDamageMultiplier(alchemyLevel: playerAlchemyLevel)
            }
            
        case .speedStriker:
            if target.source.type == .wall {
                // Первый удар тараном ломает область стен 3x3 (или 5x5 с Алхимией Ур.2+)
                let radiusTiles: Double = (!troop.hasDashed)
                ? (playerAlchemyLevel >= 2 ? 2.5 : 1.5)
                : (playerAlchemyLevel >= 2 ? 2.5 : 0.6)
                
                let center = target.centerGrid
                let targetPx = gridFloatToPoint(center)
                
                troop.rig.playAttackAnimation(
                    toward: targetPx,
                    isDashStrike: isDashStrike,
                    alchemyLevel: playerAlchemyLevel,
                    effectsLayer: effectsLayer,
                    attackInterval: interval / battleAttackSpeedMultiplier
                )
                
                if isDashStrike {
                    playMicroCameraShake(amplitude: 4.5, duration: 0.16)
                }
                
                for wall in enemyBuildings where !wall.isDestroyed && wall.source.type == .wall {
                    if abs(wall.centerGrid.x - center.x) <= radiusTiles &&
                        abs(wall.centerGrid.y - center.y) <= radiusTiles {
                        if let maxWall = troop.stats.wallBreakMaxWallLevel, wall.source.level <= maxWall {
                            applyDamageToBuilding(wall, damage: wall.currentHP, attacker: troop)
                        } else {
                            applyDamageToBuilding(wall, damage: troop.stats.damage * 2.5, attacker: troop)
                        }
                    }
                }
                
                // Талант «Стенобой» (Алхимия Lv.2): 35% ATK по зданиям в радиусе 3 кл. от точки прорыва
                if playerAlchemyLevel >= 2 {
                    for b in enemyBuildings where !b.isDestroyed && b.source.type != .wall {
                        if hypot(b.centerGrid.x - center.x, b.centerGrid.y - center.y) <= 3.0 {
                            applyDamageToBuilding(b, damage: troop.stats.damage * 0.35, attacker: troop)
                        }
                    }
                }
                
                troop.hasDashed = true
                troop.attackCooldown = interval
                return
            }
            
        case .krampus:
            if target.source.type.isLootable {
                dmg *= GameConfig.krampusStorageMultiplier
            } else {
                dmg *= GameConfig.krampusOtherMultiplier
            }
        }
        
        let targetPx = gridFloatToPoint(target.centerGrid)
        troop.rig.playAttackAnimation(
            toward: targetPx,
            isDashStrike: isDashStrike,
            alchemyLevel: playerAlchemyLevel,
            effectsLayer: effectsLayer,
            attackInterval: interval / battleAttackSpeedMultiplier
        )
        
        if isDashStrike {
            playMicroCameraShake(amplitude: 3.5, duration: 0.14)
        }
        if troop.type == .krampus && target.source.type.isLootable {
            troop.rig.spawnLootStealSpark(at: targetPx, on: effectsLayer)
        }
        
        troop.hasDashed = true
        troop.attackCooldown = interval
        applyDamageToBuilding(target, damage: dmg, attacker: troop)
    }
    
    private func applyDamageToBuilding(_ building: BattleBuildingEntity, damage: Double, attacker: BattleTroopEntity?) {
        guard !building.isDestroyed else { return }
        let actualDamage = min(building.currentHP, damage)
        building.currentHP -= actualDamage
        
        // Кража ресурсов пропорционально нанесённому урону:
        // • шахты/сборщики/хранилища — 6% от текущего запаса (raidLootShare)
        // • остальные здания (TH, стены, башни, казарма, алхимия, дом строителя) — % от maxHP (столбец Q БД)
        // + бонус КРАМПуСа (50% базово / 85% с Алхимией Lv.2)
        if building.maxHP > 0 {
            let hpRatio = actualDamage / building.maxHP
            let lootMultiplier = attacker?.type == .krampus
            ? (1.0 + GameConfig.krampusLootBonus(alchemyLevel: playerAlchemyLevel))
            : 1.0
            
            if building.source.type.isCollector || building.source.type.isStorage {
                let goldShare = building.initialGold * GameConfig.raidLootShare * hpRatio
                let elixirShare = building.initialElixir * GameConfig.raidLootShare * hpRatio
                
                building.storedGold = max(0, building.storedGold - goldShare)
                building.storedElixir = max(0, building.storedElixir - elixirShare)
                
                battleGoldLooted += goldShare * lootMultiplier
                battleElixirLooted += elixirShare * lootMultiplier
            } else if building.directLootGold > 0 || building.directLootElixir > 0 {
                battleGoldLooted += building.directLootGold * hpRatio * lootMultiplier
                battleElixirLooted += building.directLootElixir * hpRatio * lootMultiplier
            }
        }
        
        let ratio = max(0, building.currentHP / building.maxHP)
        let fullW = CGFloat(building.source.type.gridSize.width) * Self.tileSize - 4
        building.hpFill.isHidden = false
        building.hpFill.parent?.children.forEach { $0.isHidden = false }
        building.hpFill.size.width = fullW * CGFloat(ratio)
        
        if building.isDestroyed {
            let tileW = CGFloat(building.source.type.gridSize.width) * Self.tileSize
            TroopVisualRig.spawnBuildingDestructionEffect(
                at: gridFloatToPoint(building.centerGrid),
                color: color(for: building.source.type),
                tileWidth: tileW,
                on: effectsLayer
            )
            building.node.run(.sequence([
                .moveBy(x: -3, y: 0, duration: 0.04),
                .moveBy(x: 6, y: 0, duration: 0.04),
                .moveBy(x: -3, y: 0, duration: 0.04),
                .fadeAlpha(to: 0.25, duration: 0.18)
            ]))
            building.hpFill.isHidden = true
            // Сбрасываем кэш путей у всех войск, чтобы они сразу перестроились в образовавшийся проход
            for t in activeTroops {
                t.cachedPath.removeAll()
            }
        }
    }
    
    private func performDefenseAttack(building: BattleBuildingEntity, target: BattleTroopEntity) {
        var interval = building.stats.attackIntervalSec ?? 1.0
        
        if building.source.type == .xBow,
           let focusDur = building.stats.xBowFocusDurationSec,
           let focusedInt = building.stats.xBowFocusedIntervalSec,
           building.focusTimer >= focusDur {
            interval = focusedInt
        }
        
        building.attackCooldown = interval
        applyDamageToTroop(target, damage: building.stats.damage)
        
        // Особая механика CURSeR: 2 тика проклятия (на 0.8с и 1.6с) по % от текущего HP цели
        if building.source.type == .curser, let cursePct = building.stats.curserPercentPerTick {
            target.curseTicks.append((triggerIn: 0.8, percent: cursePct))
            target.curseTicks.append((triggerIn: 1.6, percent: cursePct))
            target.rig.setCursed(true)
        }
        
        spawnProjectile(
            from: gridFloatToPoint(building.centerGrid),
            to: gridFloatToPoint(target.positionGrid),
            color: building.source.type == .curser ? .systemPurple : (building.source.type == .xBow ? .systemCyan : .systemOrange)
        )
    }
    
    private func applyDamageToTroop(_ troop: BattleTroopEntity, damage: Double) {
        guard !troop.isDead else { return }
        troop.currentHP = max(0, troop.currentHP - damage)
        let ratio = troop.currentHP / troop.maxHP
        troop.hpFill.size.width = troop.rig.hpBarWidth * CGFloat(ratio)
        troop.rig.playHitFlash()
    }
    
    private func playMicroCameraShake(amplitude: CGFloat, duration: TimeInterval) {
        let step = duration / 4.0
        let shake = SKAction.sequence([
            .moveBy(x: amplitude, y: -amplitude * 0.5, duration: step),
            .moveBy(x: -amplitude * 2.0, y: amplitude, duration: step),
            .moveBy(x: amplitude * 1.5, y: -amplitude * 0.8, duration: step),
            .moveBy(x: -amplitude * 0.5, y: amplitude * 0.3, duration: step)
        ])
        worldLayer.run(shake, withKey: "camera_micro_shake")
    }
    
    // MARK: - Визуальные эффекты выстрелов
    private func spawnProjectile(from: CGPoint, to: CGPoint, color: UIColor) {
        let dot = SKShapeNode(circleOfRadius: 3.5)
        dot.fillColor = color
        dot.strokeColor = .clear
        dot.position = from
        effectsLayer.addChild(dot)
        
        let move = SKAction.move(to: to, duration: 0.12)
        dot.run(.sequence([move, .removeFromParent()]))
    }
    
    private func spawnHitEffect(at point: CGPoint, color: UIColor) {
        let spark = SKShapeNode(circleOfRadius: 6)
        spark.fillColor = color.withAlphaComponent(0.75)
        spark.strokeColor = .clear
        spark.position = point
        effectsLayer.addChild(spark)
        spark.run(.sequence([.scale(to: 1.8, duration: 0.12), .removeFromParent()]))
    }
    
    // MARK: - Подсчёт итогов боя
    private func computeDestructionAndStars() -> (percent: Int, stars: Int, thDestroyed: Bool) {
        let targetable = enemyBuildings.filter { $0.source.type != .wall }
        guard !targetable.isEmpty else { return (100, 3, true) }
        
        let destroyedCount = targetable.filter { $0.isDestroyed }.count
        let percent = Int(round(Double(destroyedCount) / Double(targetable.count) * 100.0))
        let thDestroyed = targetable.first(where: { $0.source.type == .townHall })?.isDestroyed ?? false
        
        var stars = 0
        if percent >= 50 { stars += 1 }
        if thDestroyed { stars += 1 }
        if percent == 100 { stars += 1 }
        return (percent, stars, thDestroyed)
    }
    
    private func notifyBattleHUD() {
        let stats = computeDestructionAndStars()
        gameDelegate?.sceneDidUpdateBattleHUD(
            timeRemaining: max(0, battleTimer),
            destructionPercent: stats.percent,
            stars: stats.stars,
            goldLooted: battleGoldLooted,
            elixirLooted: battleElixirLooted
        )
    }
    
    private func finishBattleNow() {
        currentState = .battleResult
        let stats = computeDestructionAndStars()
        let summary = BattleSummary(
            destructionPercent: stats.percent,
            stars: stats.stars,
            townHallDestroyed: stats.thDestroyed,
            goldLooted: floor(battleGoldLooted),
            elixirLooted: floor(battleElixirLooted)
        )
        gameDelegate?.sceneDidFinishBattle(summary: summary)
    }
    
    // MARK: - Цвета и подписи
    private func color(for type: BuildingType) -> UIColor {
        switch type {
        case .townHall:        return UIColor(red: 0.78, green: 0.22, blue: 0.18, alpha: 1.0)
        case .wall:            return UIColor(red: 0.55, green: 0.55, blue: 0.58, alpha: 1.0)
        case .builderHut:      return UIColor(red: 0.62, green: 0.42, blue: 0.22, alpha: 1.0)
        case .cannon:          return UIColor(red: 0.22, green: 0.24, blue: 0.28, alpha: 1.0)
        case .xBow:            return UIColor(red: 0.20, green: 0.45, blue: 0.72, alpha: 1.0)
        case .curser:          return UIColor(red: 0.48, green: 0.16, blue: 0.62, alpha: 1.0)
        case .goldMine:        return UIColor(red: 0.85, green: 0.65, blue: 0.12, alpha: 1.0)
        case .elixirCollector: return UIColor(red: 0.74, green: 0.24, blue: 0.66, alpha: 1.0)
        case .goldStorage:     return UIColor(red: 0.92, green: 0.76, blue: 0.20, alpha: 1.0)
        case .elixirStorage:   return UIColor(red: 0.82, green: 0.34, blue: 0.78, alpha: 1.0)
        case .barracks:        return UIColor(red: 0.72, green: 0.34, blue: 0.18, alpha: 1.0)
        case .alchemy:         return UIColor(red: 0.18, green: 0.62, blue: 0.58, alpha: 1.0)
        }
    }
    
    private func shortLabel(for type: BuildingType) -> String {
        switch type {
        case .townHall:        return "TH"
        case .wall:            return ""
        case .builderHut:      return "Строит."
        case .cannon:          return "Пушка"
        case .xBow:            return "xBow"
        case .curser:          return "CURSeR"
        case .goldMine:        return "Шахта"
        case .elixirCollector: return "Сборщик"
        case .goldStorage:     return "Хран. G"
        case .elixirStorage:   return "Хран. E"
        case .barracks:        return "Казарма"
        case .alchemy:         return "Алхимия"
        }
    }
    
    private func troopColor(for type: TroopType) -> UIColor {
        switch type {
        case .infantry:     return .systemBlue
        case .speedStriker: return .systemOrange
        case .krampus:      return .systemPink
        }
    }
}
