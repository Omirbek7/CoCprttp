import SpriteKit
import UIKit

// MARK: - Процедурные модели и анимации юнитов (100% совместимо с Swift Playgrounds, без внешних ассетов)
final class TroopVisualRig {
    let type: TroopType
    let level: Int
    
    /// Корневой узел, который двигается по карте в `unitsLayer`
    let rootNode: SKNode
    /// Узел ориентации тела (отражается по горизонтали при повороте влево/вправо)
    let facingNode: SKNode
    /// Основной корпус (наклон, дыхание, прыжок при атаке)
    let bodyNode: SKNode
    /// Поворотный шарнир оружия (меч / таран-молот / парные клинки)
    let weaponPivot: SKNode
    /// Вспомогательный узел (щит / мешок добычи / ускоритель)
    let secondaryPivot: SKNode
    /// Левая и правая ноги для цикла шага
    let leftFoot: SKShapeNode
    let rightFoot: SKShapeNode
    /// Тень на земле
    let shadowNode: SKShapeNode
    /// Аура проклятия от CURSeR
    let curseRing: SKShapeNode
    /// Кольцо ауры таланта Алхимии (Ярость / Стенобой / Ювелирный подход)
    let talentGlow: SKShapeNode
    /// Шкала HP (управляется из BaseScene, не вращается вместе с телом)
    let hpBg: SKSpriteNode
    let hpFill: SKSpriteNode
    
    private var isWalking = false
    private var isAttacking = false
    private var isDying = false
    private var currentFacing: CGFloat = 1.0
    private var lastWalkDashState = false
    
    private static let walkActionKey = "troop_walk_cycle"
    private static let idleActionKey = "troop_idle_cycle"
    private static let attackActionKey = "troop_attack_anim"
    private static let hitFlashKey = "troop_hit_flash"
    private static let cursePulseKey = "troop_curse_pulse"
    
    // Базовый размер HP-бара над юнитом
    let hpBarWidth: CGFloat
    
    // MARK: - Инициализация уникальной модели по типу и уровню
    init(type: TroopType, level: Int, alchemyLevel: Int) {
        self.type = type
        self.level = level
        self.rootNode = SKNode()
        self.facingNode = SKNode()
        self.bodyNode = SKNode()
        self.weaponPivot = SKNode()
        self.secondaryPivot = SKNode()
        
        let shadowRadius: CGSize
        let hpY: CGFloat
        switch type {
        case .infantry:
            shadowRadius = CGSize(width: 17, height: 8)
            hpY = 18
            hpBarWidth = 18
        case .speedStriker:
            shadowRadius = CGSize(width: 24, height: 11)
            hpY = 23
            hpBarWidth = 24
        case .krampus:
            shadowRadius = CGSize(width: 18, height: 8)
            hpY = 20
            hpBarWidth = 20
        }
        
        // 1. Тень на земле
        let shadow = SKShapeNode(ellipseOf: shadowRadius)
        shadow.fillColor = UIColor.black.withAlphaComponent(0.32)
        shadow.strokeColor = .clear
        shadow.position = CGPoint(x: 0, y: -7)
        shadow.zPosition = -2
        self.shadowNode = shadow
        rootNode.addChild(shadow)
        
        // 2. Кольцо проклятия (скрыто, пока нет тиков CURSeR)
        let curse = SKShapeNode(ellipseOf: CGSize(width: shadowRadius.width + 8, height: shadowRadius.height + 6))
        curse.fillColor = UIColor.systemPurple.withAlphaComponent(0.18)
        curse.strokeColor = UIColor.systemPurple.withAlphaComponent(0.9)
        curse.lineWidth = 1.6
        curse.position = CGPoint(x: 0, y: -6)
        curse.zPosition = -1
        curse.isHidden = true
        self.curseRing = curse
        rootNode.addChild(curse)
        
        // 3. Аура таланта Алхимии
        let hasTalent = (type == .infantry && alchemyLevel >= 1)
            || (type == .speedStriker && alchemyLevel >= 2)
            || (type == .krampus && alchemyLevel >= 2)
        let glowColor: UIColor = type == .infantry ? .systemYellow : (type == .speedStriker ? .systemOrange : .systemPink)
        let glow = SKShapeNode(ellipseOf: CGSize(width: shadowRadius.width + 5, height: shadowRadius.height + 3))
        glow.fillColor = glowColor.withAlphaComponent(0.14)
        glow.strokeColor = glowColor.withAlphaComponent(0.55)
        glow.lineWidth = 1.0
        glow.position = CGPoint(x: 0, y: -7)
        glow.zPosition = -1.5
        glow.isHidden = !hasTalent
        self.talentGlow = glow
        rootNode.addChild(glow)
        
        // 4. Иерархия тела
        rootNode.addChild(facingNode)
        facingNode.addChild(bodyNode)
        
        // 5. Ноги (будут переопределены по стилю ниже)
        let footSize: CGSize = type == .speedStriker ? CGSize(width: 7, height: 5) : CGSize(width: 5, height: 4)
        let footColor: UIColor = type == .infantry ? UIColor(red: 0.24, green: 0.28, blue: 0.36, alpha: 1)
            : (type == .speedStriker ? UIColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 1)
               : UIColor(red: 0.18, green: 0.08, blue: 0.14, alpha: 1))
        
        let lf = SKShapeNode(rectOf: footSize, cornerRadius: 2)
        lf.fillColor = footColor
        lf.strokeColor = UIColor.black.withAlphaComponent(0.6)
        lf.lineWidth = 0.8
        lf.position = CGPoint(x: -4, y: -6)
        lf.zPosition = 0
        self.leftFoot = lf
        bodyNode.addChild(lf)
        
        let rf = SKShapeNode(rectOf: footSize, cornerRadius: 2)
        rf.fillColor = footColor
        rf.strokeColor = UIColor.black.withAlphaComponent(0.6)
        rf.lineWidth = 0.8
        rf.position = CGPoint(x: 4, y: -6)
        rf.zPosition = 0
        self.rightFoot = rf
        bodyNode.addChild(rf)
        
        // 6. Полоска здоровья (прямо в rootNode — никогда не зеркалится)
        // Инициализируем все stored properties до вызова методов построения модели на self
        let bg = SKSpriteNode(color: UIColor.black.withAlphaComponent(0.72), size: CGSize(width: hpBarWidth + 2, height: 4.5))
        bg.anchorPoint = CGPoint(x: 0, y: 0.5)
        bg.position = CGPoint(x: -(hpBarWidth + 2) * 0.5, y: hpY)
        bg.zPosition = 20
        self.hpBg = bg
        rootNode.addChild(bg)
        
        let fill = SKSpriteNode(color: Self.hpColor(for: type), size: CGSize(width: hpBarWidth, height: 3))
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        fill.position = CGPoint(x: -hpBarWidth * 0.5, y: hpY)
        fill.zPosition = 21
        self.hpFill = fill
        rootNode.addChild(fill)
        
        // 7. Построение уникальной модели
        switch type {
        case .infantry:
            buildInfantryModel(level: level, alchemyLevel: alchemyLevel, body: bodyNode, weaponPivot: weaponPivot, secondaryPivot: secondaryPivot)
        case .speedStriker:
            buildSpeedStrikerModel(level: level, alchemyLevel: alchemyLevel, body: bodyNode, weaponPivot: weaponPivot, secondaryPivot: secondaryPivot)
        case .krampus:
            buildKrampusModel(level: level, alchemyLevel: alchemyLevel, body: bodyNode, weaponPivot: weaponPivot, secondaryPivot: secondaryPivot)
        }
        
        startIdleAnimation()
        if hasTalent {
            let pulse = SKAction.sequence([
                .fadeAlpha(to: 0.45, duration: 0.65),
                .fadeAlpha(to: 0.95, duration: 0.65)
            ])
            glow.run(.repeatForever(pulse))
        }
    }
    
    static func hpColor(for type: TroopType) -> UIColor {
        switch type {
        case .infantry:     return UIColor(red: 0.25, green: 0.80, blue: 1.00, alpha: 1.0)
        case .speedStriker: return UIColor(red: 1.00, green: 0.64, blue: 0.16, alpha: 1.0)
        case .krampus:      return UIColor(red: 1.00, green: 0.36, blue: 0.72, alpha: 1.0)
        }
    }
    
    // MARK: - 1. Модель ПЕХОТИНЦА (Авангардный мечник со щитом и плюмажем)
    private func buildInfantryModel(
        level: Int,
        alchemyLevel: Int,
        body: SKNode,
        weaponPivot: SKNode,
        secondaryPivot: SKNode
    ) {
        let isVeteran = level >= 5
        let isElite = level >= 9
        let armorPrimary = isElite
            ? UIColor(red: 0.12, green: 0.28, blue: 0.68, alpha: 1.0)
            : UIColor(red: 0.18, green: 0.44, blue: 0.85, alpha: 1.0)
        let trimColor = (isVeteran || alchemyLevel >= 1)
            ? UIColor(red: 0.98, green: 0.80, blue: 0.24, alpha: 1.0)
            : UIColor(red: 0.78, green: 0.84, blue: 0.92, alpha: 1.0)
        let plumeColor = alchemyLevel >= 1
            ? UIColor(red: 1.00, green: 0.34, blue: 0.12, alpha: 1.0)
            : (isElite ? UIColor(red: 0.98, green: 0.82, blue: 0.20, alpha: 1.0) : UIColor(red: 0.86, green: 0.22, blue: 0.22, alpha: 1.0))
        
        // Плащ за спиной
        let capePath = CGMutablePath()
        capePath.move(to: CGPoint(x: -6, y: 4))
        capePath.addLine(to: CGPoint(x: -10, y: -6))
        capePath.addLine(to: CGPoint(x: -2, y: -7))
        capePath.addLine(to: CGPoint(x: 2, y: 3))
        capePath.closeSubpath()
        let cape = SKShapeNode(path: capePath)
        cape.fillColor = plumeColor.withAlphaComponent(0.92)
        cape.strokeColor = UIColor.black.withAlphaComponent(0.45)
        cape.lineWidth = 0.8
        cape.zPosition = 1
        body.addChild(cape)
        
        // Торс / кираса
        let torso = SKShapeNode(rectOf: CGSize(width: 11, height: 10), cornerRadius: 3.5)
        torso.fillColor = armorPrimary
        torso.strokeColor = UIColor.black.withAlphaComponent(0.75)
        torso.lineWidth = 1.0
        torso.position = CGPoint(x: 0, y: -1)
        torso.zPosition = 2
        body.addChild(torso)
        
        // Пояс и пряжка
        let belt = SKShapeNode(rectOf: CGSize(width: 11, height: 2.2), cornerRadius: 0.6)
        belt.fillColor = UIColor(red: 0.32, green: 0.20, blue: 0.10, alpha: 1.0)
        belt.strokeColor = .clear
        belt.position = CGPoint(x: 0, y: -3.2)
        belt.zPosition = 2.5
        body.addChild(belt)
        
        let buckle = SKShapeNode(rectOf: CGSize(width: 3.0, height: 2.4), cornerRadius: 0.4)
        buckle.fillColor = trimColor
        buckle.strokeColor = .clear
        buckle.position = CGPoint(x: 1, y: -3.2)
        buckle.zPosition = 2.6
        body.addChild(buckle)
        
        // Наплечники
        let leftPauldron = SKShapeNode(circleOfRadius: 3.2)
        leftPauldron.fillColor = trimColor
        leftPauldron.strokeColor = UIColor.black.withAlphaComponent(0.6)
        leftPauldron.lineWidth = 0.8
        leftPauldron.position = CGPoint(x: -5.2, y: 2.5)
        leftPauldron.zPosition = 2.8
        body.addChild(leftPauldron)
        
        let rightPauldron = SKShapeNode(circleOfRadius: 3.2)
        rightPauldron.fillColor = trimColor
        rightPauldron.strokeColor = UIColor.black.withAlphaComponent(0.6)
        rightPauldron.lineWidth = 0.8
        rightPauldron.position = CGPoint(x: 5.2, y: 2.5)
        rightPauldron.zPosition = 2.8
        body.addChild(rightPauldron)
        
        // Голова и стальной шлем
        let head = SKShapeNode(circleOfRadius: 5.2)
        head.fillColor = UIColor(red: 0.72, green: 0.77, blue: 0.85, alpha: 1.0)
        head.strokeColor = UIColor.black.withAlphaComponent(0.75)
        head.lineWidth = 1.0
        head.position = CGPoint(x: 0.2, y: 6.5)
        head.zPosition = 4
        body.addChild(head)
        
        // Прорезь забрала
        let visor = SKShapeNode(rectOf: CGSize(width: 6.2, height: 1.8), cornerRadius: 0.7)
        visor.fillColor = alchemyLevel >= 1 ? UIColor.systemYellow : UIColor(red: 0.12, green: 0.15, blue: 0.22, alpha: 1.0)
        visor.strokeColor = .clear
        visor.position = CGPoint(x: 2.1, y: 6.6)
        visor.zPosition = 4.2
        body.addChild(visor)
        
        // Гребень / плюмаж на шлеме
        let plumePath = CGMutablePath()
        plumePath.move(to: CGPoint(x: 1, y: 11))
        plumePath.addQuadCurve(to: CGPoint(x: -5.5, y: 10.5), control: CGPoint(x: -2.0, y: 15.5))
        plumePath.addQuadCurve(to: CGPoint(x: -1.5, y: 9.0), control: CGPoint(x: -3.5, y: 11.8))
        plumePath.closeSubpath()
        let plume = SKShapeNode(path: plumePath)
        plume.fillColor = plumeColor
        plume.strokeColor = UIColor.black.withAlphaComponent(0.45)
        plume.lineWidth = 0.7
        plume.zPosition = 4.4
        body.addChild(plume)
        
        // Шарнир щита (вторичный)
        secondaryPivot.position = CGPoint(x: -5.0, y: 0.0)
        secondaryPivot.zPosition = 5
        body.addChild(secondaryPivot)
        
        let shieldPath = CGMutablePath()
        shieldPath.move(to: CGPoint(x: -3.8, y: 5.0))
        shieldPath.addLine(to: CGPoint(x: 3.8, y: 5.0))
        shieldPath.addLine(to: CGPoint(x: 3.8, y: -1.0))
        shieldPath.addQuadCurve(to: CGPoint(x: 0, y: -6.0), control: CGPoint(x: 3.0, y: -4.2))
        shieldPath.addQuadCurve(to: CGPoint(x: -3.8, y: -1.0), control: CGPoint(x: -3.0, y: -4.2))
        shieldPath.closeSubpath()
        let shield = SKShapeNode(path: shieldPath)
        shield.fillColor = armorPrimary
        shield.strokeColor = trimColor
        shield.lineWidth = 1.4
        secondaryPivot.addChild(shield)
        
        let shieldBoss = SKShapeNode(circleOfRadius: 1.7)
        shieldBoss.fillColor = trimColor
        shieldBoss.strokeColor = UIColor.black.withAlphaComponent(0.4)
        shieldBoss.lineWidth = 0.6
        shieldBoss.position = CGPoint(x: 0, y: 0.5)
        secondaryPivot.addChild(shieldBoss)
        
        // Шарнир меча
        weaponPivot.position = CGPoint(x: 5.5, y: 0.5)
        weaponPivot.zPosition = 3.5
        weaponPivot.zRotation = -0.35
        body.addChild(weaponPivot)
        
        // Рукоять и гарда
        let grip = SKShapeNode(rectOf: CGSize(width: 2.0, height: 4.0), cornerRadius: 0.6)
        grip.fillColor = UIColor(red: 0.36, green: 0.22, blue: 0.12, alpha: 1.0)
        grip.strokeColor = .clear
        grip.position = CGPoint(x: 0, y: -1.2)
        weaponPivot.addChild(grip)
        
        let guardBar = SKShapeNode(rectOf: CGSize(width: 6.2, height: 1.8), cornerRadius: 0.6)
        guardBar.fillColor = trimColor
        guardBar.strokeColor = UIColor.black.withAlphaComponent(0.5)
        guardBar.lineWidth = 0.6
        guardBar.position = CGPoint(x: 0, y: 1.3)
        weaponPivot.addChild(guardBar)
        
        // Клинок меча
        let bladePath = CGMutablePath()
        bladePath.move(to: CGPoint(x: -1.7, y: 2.0))
        bladePath.addLine(to: CGPoint(x: 1.7, y: 2.0))
        bladePath.addLine(to: CGPoint(x: 1.3, y: 12.2))
        bladePath.addLine(to: CGPoint(x: 0.0, y: 15.2))
        bladePath.addLine(to: CGPoint(x: -1.3, y: 12.2))
        bladePath.closeSubpath()
        let blade = SKShapeNode(path: bladePath)
        blade.fillColor = alchemyLevel >= 1
            ? UIColor(red: 1.0, green: 0.90, blue: 0.62, alpha: 1.0)
            : UIColor(red: 0.88, green: 0.93, blue: 0.98, alpha: 1.0)
        blade.strokeColor = UIColor(red: 0.25, green: 0.33, blue: 0.44, alpha: 1.0)
        blade.lineWidth = 0.9
        weaponPivot.addChild(blade)
    }
    
    // MARK: - 2. Модель УСКОРЕННОГО-УДАРНИКА (Тяжёлый штурмовой таранщик с ускорителем)
    private func buildSpeedStrikerModel(
        level: Int,
        alchemyLevel: Int,
        body: SKNode,
        weaponPivot: SKNode,
        secondaryPivot: SKNode
    ) {
        let isHeavy = level >= 4
        let isSiege = level >= 7
        let plateColor = isSiege
            ? UIColor(red: 0.22, green: 0.16, blue: 0.14, alpha: 1.0)
            : UIColor(red: 0.26, green: 0.27, blue: 0.30, alpha: 1.0)
        let accentColor = alchemyLevel >= 2
            ? UIColor(red: 1.00, green: 0.78, blue: 0.14, alpha: 1.0)
            : UIColor(red: 0.98, green: 0.44, blue: 0.10, alpha: 1.0)
        
        // Ускоритель (реактивный ранец) за спиной
        secondaryPivot.position = CGPoint(x: -8.5, y: 1.5)
        secondaryPivot.zPosition = 1
        body.addChild(secondaryPivot)
        
        let pack = SKShapeNode(rectOf: CGSize(width: 6.5, height: 10), cornerRadius: 2)
        pack.fillColor = UIColor(red: 0.36, green: 0.22, blue: 0.16, alpha: 1.0)
        pack.strokeColor = UIColor.black.withAlphaComponent(0.7)
        pack.lineWidth = 1.0
        secondaryPivot.addChild(pack)
        
        let exhaust = SKShapeNode(circleOfRadius: 2.8)
        exhaust.fillColor = UIColor(red: 1.0, green: 0.62, blue: 0.12, alpha: 0.9)
        exhaust.strokeColor = UIColor.systemRed
        exhaust.lineWidth = 0.8
        exhaust.position = CGPoint(x: -3.2, y: -1.5)
        exhaust.name = "booster_flame"
        secondaryPivot.addChild(exhaust)
        
        // Массивный бронекорпус
        let torso = SKShapeNode(rectOf: CGSize(width: 17, height: 14), cornerRadius: 5)
        torso.fillColor = plateColor
        torso.strokeColor = UIColor.black.withAlphaComponent(0.85)
        torso.lineWidth = 1.2
        torso.position = CGPoint(x: 0, y: 0)
        torso.zPosition = 2
        body.addChild(torso)
        
        // Оранжевый энергетический сердечник на груди
        let chestCore = SKShapeNode(circleOfRadius: 3.4)
        chestCore.fillColor = accentColor
        chestCore.strokeColor = UIColor(red: 1.0, green: 0.92, blue: 0.60, alpha: 1.0)
        chestCore.lineWidth = 1.0
        chestCore.position = CGPoint(x: 2.2, y: 0.5)
        chestCore.zPosition = 2.6
        body.addChild(chestCore)
        
        // Шипастые наплечники
        for xPos: CGFloat in [-8.2, 7.6] {
            let pauldron = SKShapeNode(circleOfRadius: 4.8)
            pauldron.fillColor = isHeavy ? accentColor : plateColor
            pauldron.strokeColor = UIColor.black.withAlphaComponent(0.8)
            pauldron.lineWidth = 1.0
            pauldron.position = CGPoint(x: xPos, y: 4.2)
            pauldron.zPosition = 3.0
            body.addChild(pauldron)
            
            let spikePath = CGMutablePath()
            spikePath.move(to: CGPoint(x: -1.8, y: 3.5))
            spikePath.addLine(to: CGPoint(x: xPos < 0 ? -3.0 : 3.0, y: 7.5))
            spikePath.addLine(to: CGPoint(x: 1.8, y: 3.5))
            spikePath.closeSubpath()
            let spike = SKShapeNode(path: spikePath)
            spike.fillColor = UIColor(red: 0.86, green: 0.88, blue: 0.92, alpha: 1.0)
            spike.strokeColor = UIColor.black.withAlphaComponent(0.6)
            spike.lineWidth = 0.7
            pauldron.addChild(spike)
        }
        
        // Рогатый шлем и светящийся визор
        let head = SKShapeNode(rectOf: CGSize(width: 11.5, height: 10.5), cornerRadius: 4)
        head.fillColor = plateColor
        head.strokeColor = UIColor.black.withAlphaComponent(0.85)
        head.lineWidth = 1.1
        head.position = CGPoint(x: 0.8, y: 8.6)
        head.zPosition = 4.2
        body.addChild(head)
        
        let visor = SKShapeNode(rectOf: CGSize(width: 8.0, height: 2.5), cornerRadius: 0.9)
        visor.fillColor = accentColor
        visor.strokeColor = .clear
        visor.position = CGPoint(x: 2.5, y: 8.6)
        visor.zPosition = 4.4
        body.addChild(visor)
        
        // Два коротких бронерога
        for side: CGFloat in [-1, 1] {
            let hornPath = CGMutablePath()
            hornPath.move(to: CGPoint(x: side * 4.5, y: 11.5))
            hornPath.addLine(to: CGPoint(x: side * 7.5, y: 15.6))
            hornPath.addLine(to: CGPoint(x: side * 2.2, y: 13.0))
            hornPath.closeSubpath()
            let horn = SKShapeNode(path: hornPath)
            horn.fillColor = UIColor(red: 0.92, green: 0.88, blue: 0.78, alpha: 1.0)
            horn.strokeColor = UIColor.black.withAlphaComponent(0.6)
            horn.lineWidth = 0.7
            horn.zPosition = 4.5
            body.addChild(horn)
        }
        
        // Шарнир массивного таранного молота
        weaponPivot.position = CGPoint(x: 7.0, y: 0.5)
        weaponPivot.zPosition = 5.0
        weaponPivot.zRotation = -0.55
        body.addChild(weaponPivot)
        
        let shaft = SKShapeNode(rectOf: CGSize(width: 3.2, height: 15.5), cornerRadius: 1.0)
        shaft.fillColor = UIColor(red: 0.34, green: 0.22, blue: 0.14, alpha: 1.0)
        shaft.strokeColor = UIColor.black.withAlphaComponent(0.7)
        shaft.lineWidth = 0.8
        shaft.position = CGPoint(x: 0, y: 6.5)
        weaponPivot.addChild(shaft)
        
        // Боёк тарана
        let headWidth: CGFloat = alchemyLevel >= 2 ? 14.0 : 11.8
        let hammerHead = SKShapeNode(rectOf: CGSize(width: headWidth, height: 7.6), cornerRadius: 2.0)
        hammerHead.fillColor = UIColor(red: 0.28, green: 0.28, blue: 0.32, alpha: 1.0)
        hammerHead.strokeColor = accentColor
        hammerHead.lineWidth = 1.6
        hammerHead.position = CGPoint(x: 0, y: 14.0)
        weaponPivot.addChild(hammerHead)
        
        let strikeBand = SKShapeNode(rectOf: CGSize(width: headWidth + 1.5, height: 2.4), cornerRadius: 0.8)
        strikeBand.fillColor = accentColor
        strikeBand.strokeColor = .clear
        strikeBand.position = CGPoint(x: 0, y: 14.0)
        weaponPivot.addChild(strikeBand)
    }
    
    // MARK: - 3. Модель КРАМПуСа (Рогатый похититель с мешком добычи и парными клинками)
    private func buildKrampusModel(
        level: Int,
        alchemyLevel: Int,
        body: SKNode,
        weaponPivot: SKNode,
        secondaryPivot: SKNode
    ) {
        let isMaster = level >= 4
        let furColor = isMaster
            ? UIColor(red: 0.32, green: 0.06, blue: 0.24, alpha: 1.0)
            : UIColor(red: 0.56, green: 0.12, blue: 0.38, alpha: 1.0)
        let trimColor = alchemyLevel >= 2
            ? UIColor(red: 1.00, green: 0.84, blue: 0.22, alpha: 1.0)
            : UIColor(red: 0.98, green: 0.42, blue: 0.72, alpha: 1.0)
        
        // Набитый мешок с золотом на спине (подпрыгивает при беге и краже)
        secondaryPivot.position = CGPoint(x: -7.5, y: 1.5)
        secondaryPivot.zPosition = 1.0
        body.addChild(secondaryPivot)
        
        let sack = SKShapeNode(ellipseOf: CGSize(width: 11.5, height: 12.5))
        sack.fillColor = UIColor(red: 0.54, green: 0.34, blue: 0.18, alpha: 1.0)
        sack.strokeColor = UIColor.black.withAlphaComponent(0.75)
        sack.lineWidth = 1.0
        sack.position = CGPoint(x: -1.5, y: 1.0)
        secondaryPivot.addChild(sack)
        
        let sackTie = SKShapeNode(rectOf: CGSize(width: 6.0, height: 2.2), cornerRadius: 0.8)
        sackTie.fillColor = UIColor(red: 0.98, green: 0.82, blue: 0.24, alpha: 1.0)
        sackTie.strokeColor = .clear
        sackTie.position = CGPoint(x: -0.5, y: 6.5)
        secondaryPivot.addChild(sackTie)
        
        let coin = SKShapeNode(circleOfRadius: 2.3)
        coin.fillColor = UIColor.systemYellow
        coin.strokeColor = UIColor(red: 0.72, green: 0.50, blue: 0.04, alpha: 1.0)
        coin.lineWidth = 0.7
        coin.position = CGPoint(x: 0.2, y: 8.6)
        secondaryPivot.addChild(coin)
        
        // Ловкий сутулый торс
        let torso = SKShapeNode(ellipseOf: CGSize(width: 11.5, height: 12.0))
        torso.fillColor = furColor
        torso.strokeColor = UIColor.black.withAlphaComponent(0.8)
        torso.lineWidth = 1.0
        torso.position = CGPoint(x: 0.5, y: -0.2)
        torso.zPosition = 2.0
        body.addChild(torso)
        
        // Тёмный меховой воротник
        let ruff = SKShapeNode(ellipseOf: CGSize(width: 13.0, height: 5.5))
        ruff.fillColor = UIColor(red: 0.16, green: 0.10, blue: 0.16, alpha: 1.0)
        ruff.strokeColor = trimColor.withAlphaComponent(0.6)
        ruff.lineWidth = 0.8
        ruff.position = CGPoint(x: 0.6, y: 3.8)
        ruff.zPosition = 3.0
        body.addChild(ruff)
        
        // Хитрый рогатый череп / голова
        let head = SKShapeNode(circleOfRadius: 5.4)
        head.fillColor = UIColor(red: 0.84, green: 0.22, blue: 0.48, alpha: 1.0)
        head.strokeColor = UIColor.black.withAlphaComponent(0.8)
        head.lineWidth = 1.0
        head.position = CGPoint(x: 1.2, y: 7.4)
        head.zPosition = 4.0
        body.addChild(head)
        
        // Изогнутые бараньи рога
        for side: CGFloat in [-1, 1] {
            let hornPath = CGMutablePath()
            hornPath.move(to: CGPoint(x: 1.2 + side * 3.0, y: 11.2))
            hornPath.addQuadCurve(
                to: CGPoint(x: 1.2 + side * 8.4, y: 13.2),
                control: CGPoint(x: 1.2 + side * 6.0, y: 17.5)
            )
            hornPath.addQuadCurve(
                to: CGPoint(x: 1.2 + side * 6.2, y: 10.6),
                control: CGPoint(x: 1.2 + side * 9.0, y: 11.2)
            )
            hornPath.addQuadCurve(
                to: CGPoint(x: 1.2 + side * 2.0, y: 11.0),
                control: CGPoint(x: 1.2 + side * 4.5, y: 14.0)
            )
            hornPath.closeSubpath()
            let horn = SKShapeNode(path: hornPath)
            horn.fillColor = UIColor(red: 0.90, green: 0.84, blue: 0.72, alpha: 1.0)
            horn.strokeColor = UIColor.black.withAlphaComponent(0.65)
            horn.lineWidth = 0.7
            horn.zPosition = 4.6
            body.addChild(horn)
        }
        
        // Светящиеся жёлтые глаза
        let eyeLeft = SKShapeNode(circleOfRadius: 1.35)
        eyeLeft.fillColor = UIColor.systemYellow
        eyeLeft.strokeColor = .clear
        eyeLeft.position = CGPoint(x: 1.6, y: 7.9)
        eyeLeft.zPosition = 4.4
        body.addChild(eyeLeft)
        
        let eyeRight = SKShapeNode(circleOfRadius: 1.35)
        eyeRight.fillColor = UIColor.systemYellow
        eyeRight.strokeColor = .clear
        eyeRight.position = CGPoint(x: 4.5, y: 7.9)
        eyeRight.zPosition = 4.4
        body.addChild(eyeRight)
        
        // Ухмылка
        let grinPath = CGMutablePath()
        grinPath.move(to: CGPoint(x: 1.2, y: 5.2))
        grinPath.addQuadCurve(to: CGPoint(x: 5.4, y: 5.5), control: CGPoint(x: 3.4, y: 4.0))
        let grin = SKShapeNode(path: grinPath)
        grin.strokeColor = .white
        grin.lineWidth = 1.0
        grin.zPosition = 4.4
        body.addChild(grin)
        
        // Шарнир парных изогнутых кинжалов
        weaponPivot.position = CGPoint(x: 6.0, y: 0.8)
        weaponPivot.zPosition = 5.0
        weaponPivot.zRotation = -0.25
        body.addChild(weaponPivot)
        
        for (offsetY, angle): (CGFloat, CGFloat) in [(2.2, 0.25), (-2.2, -0.35)] {
            let dagger = CGMutablePath()
            dagger.move(to: CGPoint(x: 0, y: -1.0))
            dagger.addQuadCurve(to: CGPoint(x: 9.8, y: 2.2), control: CGPoint(x: 5.6, y: -1.8))
            dagger.addQuadCurve(to: CGPoint(x: 0, y: 1.4), control: CGPoint(x: 5.4, y: 1.8))
            dagger.closeSubpath()
            let blade = SKShapeNode(path: dagger)
            blade.fillColor = trimColor
            blade.strokeColor = UIColor(red: 0.24, green: 0.08, blue: 0.22, alpha: 1.0)
            blade.lineWidth = 0.8
            blade.position = CGPoint(x: 0, y: offsetY)
            blade.zRotation = angle
            weaponPivot.addChild(blade)
        }
    }
    
    // MARK: - Ориентация и цикл ходьбы / покоя
    func face(towardX dx: CGFloat) {
        if abs(dx) < 0.05 { return }
        let desired: CGFloat = dx >= 0 ? 1.0 : -1.0
        if desired != currentFacing {
            currentFacing = desired
            facingNode.xScale = desired
        }
    }
    
    func setWalking(_ walking: Bool, isDashing: Bool = false) {
        if isDying { return }
        if walking == isWalking && (!walking || isDashing == lastWalkDashState) { return }
        isWalking = walking
        lastWalkDashState = isDashing
        
        bodyNode.removeAction(forKey: Self.walkActionKey)
        leftFoot.removeAction(forKey: Self.walkActionKey)
        rightFoot.removeAction(forKey: Self.walkActionKey)
        secondaryPivot.removeAction(forKey: Self.walkActionKey)
        
        if walking {
            bodyNode.removeAction(forKey: Self.idleActionKey)
            let cycleDuration: TimeInterval = {
                switch type {
                case .infantry:     return 0.24
                case .speedStriker: return isDashing ? 0.14 : 0.30
                case .krampus:      return 0.16
                }
            }()
            let hopHeight: CGFloat = isDashing ? 4.5 : (type == .krampus ? 3.5 : 2.2)
            let leanAngle: CGFloat = isDashing ? -0.24 : (type == .krampus ? -0.14 : -0.06)
            
            let bob = SKAction.sequence([
                .group([
                    .moveTo(y: hopHeight, duration: cycleDuration * 0.5),
                    .rotate(toAngle: leanAngle, duration: cycleDuration * 0.5)
                ]),
                .group([
                    .moveTo(y: 0, duration: cycleDuration * 0.5),
                    .rotate(toAngle: leanAngle * 0.35, duration: cycleDuration * 0.5)
                ])
            ])
            bob.timingMode = .easeInEaseOut
            bodyNode.run(.repeatForever(bob), withKey: Self.walkActionKey)
            
            let stride: CGFloat = type == .speedStriker ? 4.0 : 3.2
            let lfAction = SKAction.sequence([
                .moveTo(x: -4 + stride, duration: cycleDuration),
                .moveTo(x: -4 - stride, duration: cycleDuration)
            ])
            let rfAction = SKAction.sequence([
                .moveTo(x: 4 - stride, duration: cycleDuration),
                .moveTo(x: 4 + stride, duration: cycleDuration)
            ])
            leftFoot.run(.repeatForever(lfAction), withKey: Self.walkActionKey)
            rightFoot.run(.repeatForever(rfAction), withKey: Self.walkActionKey)
            
            if type == .krampus {
                let sackBounce = SKAction.sequence([
                    .rotate(toAngle: 0.18, duration: cycleDuration * 0.5),
                    .rotate(toAngle: -0.16, duration: cycleDuration * 0.5)
                ])
                secondaryPivot.run(.repeatForever(sackBounce), withKey: Self.walkActionKey)
            }
            
            if let flame = secondaryPivot.childNode(withName: "booster_flame") {
                flame.isHidden = !isDashing
                if isDashing {
                    flame.setScale(1.35)
                }
            }
        } else {
            bodyNode.position = .zero
            bodyNode.zRotation = 0
            leftFoot.position = CGPoint(x: -4, y: -6)
            rightFoot.position = CGPoint(x: 4, y: -6)
            secondaryPivot.zRotation = 0
            if let flame = secondaryPivot.childNode(withName: "booster_flame") {
                flame.isHidden = true
            }
            startIdleAnimation()
        }
    }
    
    private func startIdleAnimation() {
        guard !isDying && !isAttacking else { return }
        let breath = SKAction.sequence([
            .scaleX(to: 1.03, y: 0.96, duration: 0.55),
            .scaleX(to: 0.98, y: 1.04, duration: 0.55)
        ])
        bodyNode.run(.repeatForever(breath), withKey: Self.idleActionKey)
    }
    
    // MARK: - Уникальные анимации АТАКИ
    func playAttackAnimation(
        toward targetPoint: CGPoint,
        isDashStrike: Bool,
        alchemyLevel: Int,
        effectsLayer: SKNode,
        attackInterval: TimeInterval
    ) {
        guard !isDying else { return }
        let fromPoint = rootNode.position
        let dx = targetPoint.x - fromPoint.x
        let dy = targetPoint.y - fromPoint.y
        face(towardX: dx)
        
        let worldAngle = atan2(dy, dx)
        setWalking(false, isDashing: false)
        isAttacking = true
        bodyNode.removeAction(forKey: Self.idleActionKey)
        bodyNode.removeAction(forKey: Self.attackActionKey)
        weaponPivot.removeAction(forKey: Self.attackActionKey)
        secondaryPivot.removeAction(forKey: Self.attackActionKey)
        
        let speedScale = max(0.35, min(1.0, attackInterval / 0.65))
        
        switch type {
        case .infantry:
            let lungeX = cos(worldAngle) * 7.0 * currentFacing
            let lungeY = sin(worldAngle) * 4.5
            let isRage = alchemyLevel >= 1
            
            // Замах и рубящий удар мечом
            let weaponSwing = SKAction.sequence([
                .rotate(toAngle: 0.85, duration: 0.11 * speedScale),
                .rotate(toAngle: -1.75, duration: 0.08 * speedScale),
                .wait(forDuration: 0.05 * speedScale),
                .rotate(toAngle: -0.35, duration: 0.14 * speedScale)
            ])
            weaponPivot.run(weaponSwing, withKey: Self.attackActionKey)
            
            // Щит вперёд при ударе
            let shieldPush = SKAction.sequence([
                .moveBy(x: -2.0, y: 1.0, duration: 0.10 * speedScale),
                .moveBy(x: 4.5, y: -1.0, duration: 0.08 * speedScale),
                .move(to: CGPoint(x: -5.0, y: 0.0), duration: 0.15 * speedScale)
            ])
            secondaryPivot.run(shieldPush, withKey: Self.attackActionKey)
            
            let bodyLunge = SKAction.sequence([
                .group([
                    .moveBy(x: -2.0, y: 0, duration: 0.10 * speedScale),
                    .rotate(toAngle: 0.12, duration: 0.10 * speedScale)
                ]),
                .group([
                    .moveBy(x: lungeX + 2.0, y: lungeY, duration: 0.08 * speedScale),
                    .rotate(toAngle: -0.22, duration: 0.08 * speedScale),
                    .run { [weak self] in
                        guard let self else { return }
                        Self.spawnSlashArc(
                            at: self.rootNode.position,
                            angle: worldAngle,
                            radius: isRage ? 22 : 17,
                            color: isRage ? .systemOrange : .systemCyan,
                            on: effectsLayer
                        )
                    }
                ]),
                .group([
                    .move(to: .zero, duration: 0.16 * speedScale),
                    .rotate(toAngle: 0, duration: 0.16 * speedScale)
                ]),
                .run { [weak self] in
                    self?.isAttacking = false
                    self?.startIdleAnimation()
                }
            ])
            bodyNode.run(bodyLunge, withKey: Self.attackActionKey)
            
        case .speedStriker:
            let heavyScale = isDashStrike ? 1.35 : 1.0
            let lungeX = cos(worldAngle) * (isDashStrike ? 12.0 : 8.0) * currentFacing
            let lungeY = sin(worldAngle) * (isDashStrike ? 8.0 : 5.0)
            let isWallBreaker = alchemyLevel >= 2
            
            let hammerSwing = SKAction.sequence([
                .rotate(toAngle: 1.45, duration: 0.16 * speedScale),
                .rotate(toAngle: -2.10, duration: 0.09 * speedScale),
                .wait(forDuration: 0.07 * speedScale),
                .rotate(toAngle: -0.55, duration: 0.22 * speedScale)
            ])
            weaponPivot.run(hammerSwing, withKey: Self.attackActionKey)
            
            let bodySlam = SKAction.sequence([
                .group([
                    .scaleX(to: 1.12, y: 0.86, duration: 0.14 * speedScale),
                    .rotate(toAngle: 0.18, duration: 0.14 * speedScale)
                ]),
                .group([
                    .moveBy(x: lungeX, y: lungeY, duration: 0.09 * speedScale),
                    .scaleX(to: 0.90 * heavyScale, y: 1.12, duration: 0.09 * speedScale),
                    .rotate(toAngle: -0.28, duration: 0.09 * speedScale),
                    .run {
                        let shockRadius: CGFloat = isDashStrike
                            ? (isWallBreaker ? 62 : 42)
                            : 24
                        Self.spawnShockwave(
                            at: targetPoint,
                            radius: shockRadius,
                            color: isWallBreaker ? .systemYellow : .systemOrange,
                            lineWidth: isDashStrike ? 4.0 : 2.5,
                            on: effectsLayer
                        )
                        Self.spawnDebrisBurst(
                            at: targetPoint,
                            count: isDashStrike ? 10 : 5,
                            color: isDashStrike ? UIColor.systemOrange : UIColor.lightGray,
                            spread: isDashStrike ? 38 : 20,
                            on: effectsLayer
                        )
                    }
                ]),
                .group([
                    .move(to: .zero, duration: 0.22 * speedScale),
                    .scale(to: 1.0, duration: 0.22 * speedScale),
                    .rotate(toAngle: 0, duration: 0.22 * speedScale)
                ]),
                .run { [weak self] in
                    self?.isAttacking = false
                    self?.startIdleAnimation()
                }
            ])
            bodyNode.run(bodySlam, withKey: Self.attackActionKey)
            
        case .krampus:
            let lungeX = cos(worldAngle) * 7.5 * currentFacing
            let lungeY = sin(worldAngle) * 5.0
            let isJewelry = alchemyLevel >= 2
            
            // Быстрый двойной взмах кинжалами
            let clawFlurry = SKAction.sequence([
                .rotate(toAngle: 0.65, duration: 0.05 * speedScale),
                .rotate(toAngle: -1.35, duration: 0.06 * speedScale),
                .rotate(toAngle: 0.55, duration: 0.05 * speedScale),
                .rotate(toAngle: -1.10, duration: 0.06 * speedScale),
                .rotate(toAngle: -0.25, duration: 0.08 * speedScale)
            ])
            weaponPivot.run(clawFlurry, withKey: Self.attackActionKey)
            
            // Мешок подпрыгивает от жадности
            let sackJump = SKAction.sequence([
                .moveBy(x: 0, y: 4.5, duration: 0.08 * speedScale),
                .move(to: CGPoint(x: -7.5, y: 1.5), duration: 0.14 * speedScale)
            ])
            secondaryPivot.run(sackJump, withKey: Self.attackActionKey)
            
            let bodyDart = SKAction.sequence([
                .group([
                    .moveBy(x: lungeX, y: lungeY, duration: 0.08 * speedScale),
                    .rotate(toAngle: -0.20, duration: 0.08 * speedScale),
                    .run { [weak self] in
                        guard let self else { return }
                        Self.spawnSlashArc(
                            at: self.rootNode.position,
                            angle: worldAngle + 0.25,
                            radius: 16,
                            color: .systemPink,
                            on: effectsLayer
                        )
                        Self.spawnSlashArc(
                            at: self.rootNode.position,
                            angle: worldAngle - 0.30,
                            radius: 15,
                            color: isJewelry ? .systemYellow : .white,
                            on: effectsLayer
                        )
                        if isJewelry {
                            Self.spawnCoinBurst(at: targetPoint, count: 4, on: effectsLayer)
                        }
                    }
                ]),
                .group([
                    .move(to: .zero, duration: 0.16 * speedScale),
                    .rotate(toAngle: 0, duration: 0.16 * speedScale)
                ]),
                .run { [weak self] in
                    self?.isAttacking = false
                    self?.startIdleAnimation()
                }
            ])
            bodyNode.run(bodyDart, withKey: Self.attackActionKey)
        }
    }
    
    // MARK: - Обратная связь: получение урона, след рывка, проклятие
    func playHitFlash() {
        guard !isDying else { return }
        bodyNode.removeAction(forKey: Self.hitFlashKey)
        let flash = SKAction.sequence([
            .fadeAlpha(to: 0.55, duration: 0.045),
            .fadeAlpha(to: 1.0, duration: 0.08)
        ])
        bodyNode.run(flash, withKey: Self.hitFlashKey)
    }
    
    func setCursed(_ active: Bool) {
        curseRing.isHidden = !active
        if active {
            if curseRing.action(forKey: Self.cursePulseKey) == nil {
                let pulse = SKAction.sequence([
                    .group([
                        .scale(to: 1.18, duration: 0.35),
                        .fadeAlpha(to: 0.45, duration: 0.35)
                    ]),
                    .group([
                        .scale(to: 0.96, duration: 0.35),
                        .fadeAlpha(to: 0.95, duration: 0.35)
                    ])
                ])
                curseRing.run(.repeatForever(pulse), withKey: Self.cursePulseKey)
            }
        } else {
            curseRing.removeAction(forKey: Self.cursePulseKey)
            curseRing.setScale(1.0)
        }
    }
    
    func spawnDashTrail(on effectsLayer: SKNode) {
        guard !isDying && type == .speedStriker else { return }
        let puff = SKShapeNode(circleOfRadius: 5.5)
        puff.fillColor = UIColor.systemOrange.withAlphaComponent(0.65)
        puff.strokeColor = UIColor.systemYellow.withAlphaComponent(0.45)
        puff.lineWidth = 1.0
        puff.position = CGPoint(x: rootNode.position.x - currentFacing * 8, y: rootNode.position.y - 2)
        puff.zPosition = -1
        effectsLayer.addChild(puff)
        
        let fade = SKAction.group([
            .scale(to: 0.15, duration: 0.24),
            .fadeOut(withDuration: 0.24),
            .moveBy(x: -currentFacing * 6, y: 3, duration: 0.24)
        ])
        puff.run(.sequence([fade, .removeFromParent()]))
    }
    
    func spawnLootStealSpark(at buildingPoint: CGPoint, on effectsLayer: SKNode) {
        Self.spawnCoinBurst(at: buildingPoint, count: 3, on: effectsLayer)
    }
    
    // MARK: - Уникальные анимации УНИЧТОЖЕНИЯ (Гибель юнита)
    func playDeathAnimation(on effectsLayer: SKNode) {
        guard !isDying else { return }
        isDying = true
        
        // Убираем все текущие циклы и HP-бар
        bodyNode.removeAllActions()
        weaponPivot.removeAllActions()
        secondaryPivot.removeAllActions()
        leftFoot.removeAllActions()
        rightFoot.removeAllActions()
        curseRing.removeAllActions()
        curseRing.isHidden = true
        talentGlow.removeAllActions()
        talentGlow.isHidden = true
        hpBg.isHidden = true
        hpFill.isHidden = true
        
        let deathPos = rootNode.position
        
        switch type {
        case .infantry:
            // Рыцарь отлетает назад, падает набок, щит/искры разлетаются, синий дымок духа поднимается вверх
            let tumble = SKAction.sequence([
                .group([
                    .moveBy(x: -currentFacing * 9, y: 8, duration: 0.14),
                    .rotate(toAngle: currentFacing * 1.45, duration: 0.22),
                    .scaleX(to: 1.05, y: 0.85, duration: 0.22)
                ]),
                .moveBy(x: 0, y: -10, duration: 0.14),
                .wait(forDuration: 0.12),
                .fadeOut(withDuration: 0.32)
            ])
            bodyNode.run(tumble)
            shadowNode.run(.sequence([.scale(to: 1.25, duration: 0.25), .fadeOut(withDuration: 0.40)]))
            
            Self.spawnDebrisBurst(at: deathPos, count: 7, color: UIColor(red: 0.72, green: 0.84, blue: 1.0, alpha: 1.0), spread: 26, on: effectsLayer)
            Self.spawnSmokePuff(at: deathPos, color: UIColor.systemCyan.withAlphaComponent(0.75), count: 4, rise: 22, on: effectsLayer)
            
        case .speedStriker:
            // Перегрев реактора и тяжёлый взрыв брони с обломками и дымом
            Self.spawnShockwave(at: deathPos, radius: 34, color: .systemOrange, lineWidth: 3.5, on: effectsLayer)
            Self.spawnDebrisBurst(at: deathPos, count: 12, color: UIColor(red: 0.32, green: 0.32, blue: 0.36, alpha: 1.0), spread: 40, on: effectsLayer)
            Self.spawnDebrisBurst(at: deathPos, count: 6, color: .systemOrange, spread: 34, on: effectsLayer)
            Self.spawnSmokePuff(at: deathPos, color: UIColor(red: 0.22, green: 0.20, blue: 0.22, alpha: 0.85), count: 6, rise: 28, on: effectsLayer)
            
            let overload = SKAction.sequence([
                .group([
                    .scale(to: 1.28, duration: 0.10),
                    .fadeAlpha(to: 0.45, duration: 0.06)
                ]),
                .group([
                    .rotate(toAngle: -currentFacing * 1.6, duration: 0.20),
                    .scaleX(to: 1.15, y: 0.65, duration: 0.20),
                    .fadeOut(withDuration: 0.34)
                ])
            ])
            bodyNode.run(overload)
            shadowNode.run(.sequence([.scale(to: 1.4, duration: 0.18), .fadeOut(withDuration: 0.34)]))
            
        case .krampus:
            // Испуганный подпрыг с оборотом, мешок разрывается дождём золотых монет и пурпурным облаком!
            Self.spawnCoinBurst(at: deathPos, count: 10, on: effectsLayer)
            Self.spawnSmokePuff(at: deathPos, color: UIColor.systemPink.withAlphaComponent(0.75), count: 5, rise: 26, on: effectsLayer)
            Self.spawnShockwave(at: deathPos, radius: 26, color: .systemPink, lineWidth: 2.2, on: effectsLayer)
            
            let popSpin = SKAction.sequence([
                .group([
                    .moveBy(x: 0, y: 14, duration: 0.16),
                    .rotate(byAngle: .pi * 2.0, duration: 0.26),
                    .scale(to: 1.22, duration: 0.16)
                ]),
                .group([
                    .scale(to: 0.08, duration: 0.20),
                    .fadeOut(withDuration: 0.20)
                ])
            ])
            bodyNode.run(popSpin)
            shadowNode.run(.fadeOut(withDuration: 0.30))
        }
        
        // Гарантированно удаляем корневой узел после завершения анимации
        rootNode.run(.sequence([.wait(forDuration: 0.85), .removeFromParent()]))
    }
    
    // MARK: - Процедурные VFX-хелперы (общие для юнитов, зданий и зелий)
    static func spawnSlashArc(at origin: CGPoint, angle: CGFloat, radius: CGFloat, color: UIColor, on layer: SKNode) {
        let path = CGMutablePath()
        path.addArc(
            center: .zero,
            radius: radius,
            startAngle: angle - 0.85,
            endAngle: angle + 0.85,
            clockwise: false
        )
        let arc = SKShapeNode(path: path)
        arc.strokeColor = color
        arc.lineWidth = 3.5
        arc.lineCap = .round
        arc.fillColor = .clear
        arc.position = origin
        arc.zPosition = 25
        layer.addChild(arc)
        
        let anim = SKAction.group([
            .scale(to: 1.32, duration: 0.16),
            .fadeOut(withDuration: 0.16)
        ])
        arc.run(.sequence([anim, .removeFromParent()]))
    }
    
    static func spawnShockwave(at center: CGPoint, radius: CGFloat, color: UIColor, lineWidth: CGFloat, on layer: SKNode) {
        let ring = SKShapeNode(circleOfRadius: max(4, radius * 0.25))
        ring.strokeColor = color
        ring.fillColor = color.withAlphaComponent(0.18)
        ring.lineWidth = lineWidth
        ring.position = center
        ring.zPosition = 24
        layer.addChild(ring)
        
        let expand = SKAction.group([
            .scale(to: 4.0, duration: 0.30),
            .fadeOut(withDuration: 0.30)
        ])
        expand.timingMode = .easeOut
        ring.run(.sequence([expand, .removeFromParent()]))
    }
    
    static func spawnDebrisBurst(at origin: CGPoint, count: Int, color: UIColor, spread: CGFloat, on layer: SKNode) {
        for i in 0..<count {
            let chunk = SKShapeNode(rectOf: CGSize(width: CGFloat.random(in: 3.0...6.0), height: CGFloat.random(in: 3.0...5.5)), cornerRadius: 1.0)
            chunk.fillColor = color
            chunk.strokeColor = UIColor.black.withAlphaComponent(0.45)
            chunk.lineWidth = 0.6
            chunk.position = origin
            chunk.zPosition = 26
            layer.addChild(chunk)
            
            let angle = (CGFloat(i) / CGFloat(max(1, count))) * (.pi * 2) + CGFloat.random(in: -0.35...0.35)
            let dist = CGFloat.random(in: spread * 0.45...spread)
            let dx = cos(angle) * dist
            let dy = sin(angle) * dist
            let dur = TimeInterval.random(in: 0.32...0.52)
            
            let move = SKAction.sequence([
                .moveBy(x: dx * 0.55, y: dy * 0.55 + 12, duration: dur * 0.45),
                .moveBy(x: dx * 0.45, y: dy * 0.45 - 16, duration: dur * 0.55)
            ])
            let spin = SKAction.rotate(byAngle: CGFloat.random(in: -5.0...5.0), duration: dur)
            let fade = SKAction.sequence([.wait(forDuration: dur * 0.45), .fadeOut(withDuration: dur * 0.55)])
            chunk.run(.sequence([.group([move, spin, fade]), .removeFromParent()]))
        }
    }
    
    static func spawnCoinBurst(at origin: CGPoint, count: Int, on layer: SKNode) {
        for i in 0..<count {
            let coin = SKShapeNode(circleOfRadius: CGFloat.random(in: 2.3...3.4))
            coin.fillColor = i % 2 == 0 ? .systemYellow : UIColor(red: 1.0, green: 0.72, blue: 0.14, alpha: 1.0)
            coin.strokeColor = UIColor(red: 0.65, green: 0.42, blue: 0.0, alpha: 1.0)
            coin.lineWidth = 0.7
            coin.position = origin
            coin.zPosition = 27
            layer.addChild(coin)
            
            let angle = CGFloat.random(in: 0...(2 * .pi))
            let dist = CGFloat.random(in: 12...32)
            let dur = TimeInterval.random(in: 0.38...0.60)
            
            let arc = SKAction.sequence([
                .moveBy(x: cos(angle) * dist * 0.55, y: sin(angle) * dist * 0.4 + 18, duration: dur * 0.45),
                .moveBy(x: cos(angle) * dist * 0.45, y: -22, duration: dur * 0.55)
            ])
            let twinkle = SKAction.sequence([.wait(forDuration: dur * 0.5), .fadeOut(withDuration: dur * 0.5)])
            coin.run(.sequence([.group([arc, twinkle]), .removeFromParent()]))
        }
    }
    
    static func spawnSmokePuff(at origin: CGPoint, color: UIColor, count: Int, rise: CGFloat, on layer: SKNode) {
        for _ in 0..<count {
            let puff = SKShapeNode(circleOfRadius: CGFloat.random(in: 5.0...9.0))
            puff.fillColor = color
            puff.strokeColor = .clear
            puff.position = CGPoint(
                x: origin.x + CGFloat.random(in: -8...8),
                y: origin.y + CGFloat.random(in: -6...6)
            )
            puff.zPosition = 23
            layer.addChild(puff)
            
            let dur = TimeInterval.random(in: 0.42...0.68)
            let anim = SKAction.group([
                .moveBy(x: CGFloat.random(in: -10...10), y: rise + CGFloat.random(in: 0...10), duration: dur),
                .scale(to: CGFloat.random(in: 1.5...2.2), duration: dur),
                .fadeOut(withDuration: dur)
            ])
            anim.timingMode = .easeOut
            puff.run(.sequence([anim, .removeFromParent()]))
        }
    }
    
    static func spawnBuildingDestructionEffect(at center: CGPoint, color: UIColor, tileWidth: CGFloat, on layer: SKNode) {
        let spread = max(24, tileWidth * 0.65)
        spawnShockwave(at: center, radius: spread, color: .systemOrange, lineWidth: 3.0, on: layer)
        spawnDebrisBurst(at: center, count: 12, color: color, spread: spread, on: layer)
        spawnSmokePuff(at: center, color: UIColor(white: 0.35, alpha: 0.78), count: 7, rise: 24, on: layer)
    }
    
    static func spawnMeteorImpactEffect(at center: CGPoint, radiusPx: CGFloat, on layer: SKNode) {
        // Падающий огненный шар сверху
        let meteor = SKShapeNode(circleOfRadius: 16)
        meteor.fillColor = UIColor(red: 1.0, green: 0.42, blue: 0.08, alpha: 1.0)
        meteor.strokeColor = .systemYellow
        meteor.lineWidth = 3.0
        meteor.position = CGPoint(x: center.x + 85, y: center.y + 180)
        meteor.zPosition = 40
        layer.addChild(meteor)
        
        let fall = SKAction.move(to: center, duration: 0.28)
        fall.timingMode = .easeIn
        meteor.run(.sequence([
            fall,
            .run {
                spawnShockwave(at: center, radius: radiusPx, color: .systemRed, lineWidth: 5.0, on: layer)
                spawnShockwave(at: center, radius: radiusPx * 0.72, color: .systemYellow, lineWidth: 3.0, on: layer)
                spawnDebrisBurst(at: center, count: 16, color: .systemOrange, spread: radiusPx * 0.85, on: layer)
                spawnSmokePuff(at: center, color: UIColor(red: 0.25, green: 0.16, blue: 0.12, alpha: 0.85), count: 10, rise: 34, on: layer)
            },
            .removeFromParent()
        ]))
    }
}
