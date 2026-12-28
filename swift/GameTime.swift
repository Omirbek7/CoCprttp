import Foundation

/// Кастомная шкала игрового времени для добычи ресурсов и таймеров улучшения.
/// Бой и анимации интерфейса работают в стандартных реальных секундах.
public enum GameTime {
    /// 1 тик 1-го типа (игровая секунда) = 1.6 реальных секунд
    public static let realSecondsPerTSec: Double = 1.6
    
    /// 1 тик 2-го типа (игровая минута) = 38.4 tSec (61.44 реальных секунд)
    public static let tSecPerTMin: Double = 38.4
    
    /// 1 тик 3-го типа (игровой час) = 61.44 tMin (2359.296 tSec / 3774.8736 реальных секунд)
    public static let tMinPerTHour: Double = 61.44
    
    /// Производные константы для прямых расчётов
    public static var tSecPerTHour: Double {
        tSecPerTMin * tMinPerTHour // 2359.296 tSec
    }
    
    public static var realSecondsPerTMin: Double {
        tSecPerTMin * realSecondsPerTSec // 61.44 с
    }
    
    public static var realSecondsPerTHour: Double {
        tSecPerTHour * realSecondsPerTSec // 3774.8736 с
    }
    
    // MARK: - Конвертация
    
    public static func realSecondsToTSec(_ realSeconds: TimeInterval) -> Double {
        max(0, realSeconds) / realSecondsPerTSec
    }
    
    public static func tSecToRealSeconds(_ tSec: Double) -> TimeInterval {
        max(0, tSec) * realSecondsPerTSec
    }
    
    public static func tMinToTSec(_ tMin: Double) -> Double {
        max(0, tMin) * tSecPerTMin
    }
    
    public static func tSecToTMin(_ tSec: Double) -> Double {
        max(0, tSec) / tSecPerTMin
    }
    
    public static func tHourToTSec(_ tHour: Double) -> Double {
        max(0, tHour) * tSecPerTHour
    }
    
    public static func tSecToTHour(_ tSec: Double) -> Double {
        max(0, tSec) / tSecPerTHour
    }
    
    // MARK: - Оффлайн-прогресс
    
    /// Возвращает количество прошедших игровых тиков 1-го типа (tSec) между двумя реальными датами.
    public static func elapsedTSec(since lastSavedAt: Date, now: Date = Date()) -> Double {
        let realDelta = now.timeIntervalSince(lastSavedAt)
        return realSecondsToTSec(realDelta)
    }
    
    // MARK: - Форматирование для UI
    
    /// Форматирует длительность в tSec в читаемый вид с указанием игрового и реального времени.
    public static func formatDuration(tSec: Double) -> String {
        let clamped = max(0, tSec)
        let realSec = Int(round(tSecToRealSeconds(clamped)))
        let realMinutes = realSec / 60
        let remSeconds = realSec % 60
        
        let realPart = realMinutes > 0
        ? String(format: "%dм %02dс", realMinutes, remSeconds)
        : "\(remSeconds)с"
        
        if clamped >= tSecPerTHour {
            let hours = tSecToTHour(clamped)
            return String(format: "%.2f tHour (%@)", hours, realPart)
        } else if clamped >= tSecPerTMin {
            let mins = tSecToTMin(clamped)
            return String(format: "%.2f tMin (%@)", mins, realPart)
        } else {
            return String(format: "%.1f tSec (%@)", clamped, realPart)
        }
    }
}



