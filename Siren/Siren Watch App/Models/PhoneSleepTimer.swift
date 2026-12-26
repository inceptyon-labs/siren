import Foundation

struct PhoneSleepTimer {
  let selection: TimerPickerSheet.Selection
  let chapterEstimates: [TimeInterval]

  init?(dictionary: [String: Any]) {
    guard dictionary["error"] == nil else { return nil }

    if let remaining = dictionary["remaining"] as? Double {
      selection = .endsAt(Date().addingTimeInterval(remaining))
    } else {
      selection = .none
    }

    chapterEstimates = dictionary["chapterEstimates"] as? [Double] ?? []
  }
}
