import Foundation

/// The app's and the widgets' own words, in the page's six languages. The
/// page's language decides (it is sent over the bridge and stored with the
/// widgets' data); before the page has said, the phone's own.
enum L10n {
    static let languages = ["en", "ko", "vi", "ja", "zh-hans", "zh-hant"]

    /// The page sends "zh-Hans"; everything here compares lower case.
    static func lang(_ code: String?) -> String {
        if let code = code?.lowercased(), languages.contains(code) { return code }
        let phone = (Locale.preferredLanguages.first ?? "en").lowercased()
        if phone.hasPrefix("zh-hant") || phone.hasPrefix("zh-tw") || phone.hasPrefix("zh-hk") || phone.hasPrefix("zh-mo") { return "zh-hant" }
        if phone.hasPrefix("zh") { return "zh-hans" }
        let two = String(phone.prefix(2))
        return languages.contains(two) ? two : "en"
    }

    static func locale(_ lang: String) -> Locale {
        switch lang.lowercased() {
        case "ko": return Locale(identifier: "ko_KR")
        case "vi": return Locale(identifier: "vi_VN")
        case "ja": return Locale(identifier: "ja_JP")
        case "zh-hans": return Locale(identifier: "zh_CN")
        case "zh-hant": return Locale(identifier: "zh_TW")
        default: return Locale(identifier: "en_US")
        }
    }

    static func t(_ key: String, _ lang: String) -> String {
        guard let row = table[key] else { return key }
        switch lang.lowercased() {
        case "ko": return row.1
        case "vi": return row.2
        case "ja": return more[key]?.0 ?? row.0
        case "zh-hans": return more[key]?.1 ?? row.0
        case "zh-hant": return more[key]?.2 ?? row.0
        default: return row.0
        }
    }

    /// A word with a number in it: `key` is the plural ("{n} days left"),
    /// `key + "One"` the singular, used for exactly 1. Only English inflects;
    /// Korean, Vietnamese, Japanese and Chinese have one form, the same text
    /// in both entries.
    static func count(_ key: String, _ n: Int, _ lang: String) -> String {
        let form = n == 1 && table[key + "One"] != nil ? key + "One" : key
        return t(form, lang).replacingOccurrences(of: "{n}", with: String(n))
    }

    private static let table: [String: (String, String, String)] = [
        // Alerts from the page.
        "ok": ("OK", "확인", "OK"),
        "cancel": ("Cancel", "취소", "Hủy"),
        // No connection on the first load.
        "offlineTitle": ("You're offline", "인터넷에 연결되어 있지 않아요", "Bạn đang ngoại tuyến"),
        "offlineBody": ("Check your connection and try again.", "연결을 확인한 뒤 다시 시도해 주세요.", "Hãy kiểm tra kết nối rồi thử lại."),
        "retry": ("Try again", "다시 시도", "Thử lại"),
        // The Face ID lock.
        "lockTitle": ("Locked", "잠겨 있어요", "Đã khóa"),
        "unlock": ("Unlock", "잠금 해제", "Mở khóa"),
        "lockReason": ("Unlock your tracker", "트래커의 잠금을 해제합니다", "Mở khóa ứng dụng"),
        // Holding a link to another site.
        "open": ("Open", "열기", "Mở"),
        "openInSafari": ("Open in Safari", "Safari에서 열기", "Mở trong Safari"),
        "copyLink": ("Copy link", "링크 복사", "Sao chép liên kết"),
        "share": ("Share", "공유", "Chia sẻ"),

        // Widgets: names in the widget gallery.
        "wUpNextName": ("Up next", "다가오는 일", "Việc sắp tới"),
        "wUpNextDesc": ("This month and what is coming up.", "이번 달과 다가오는 일.", "Tháng này và những việc sắp tới."),
        "wWeekName": ("Week", "이번 주", "Tuần"),
        "wWeekDesc": ("Your week, day by day.", "이번 주를 하루씩.", "Tuần của bạn, từng ngày."),
        "wDayName": ("Day", "하루", "Ngày"),
        "wDayDesc": ("Today's events and to-dos in order.", "오늘의 일정과 할 일을 순서대로.", "Sự kiện và việc cần làm hôm nay theo thứ tự."),
        "wMonthName": ("Five weeks", "5주", "Năm tuần"),
        "wMonthDesc": ("Last week and the four after it.", "지난주와 그 뒤 4주.", "Tuần trước và bốn tuần sau đó."),
        "wTodoName": ("To-dos", "할 일", "Việc cần làm"),
        "wTodoDesc": ("One of your to-do lists.", "할 일 목록 하나.", "Một danh sách việc cần làm."),
        "wYearName": ("Year", "올해", "Năm"),
        "wYearDesc": ("How much of the year has gone.", "올해가 얼마나 지났는지.", "Một năm đã trôi qua bao nhiêu."),
        "wStudyName": ("Today", "오늘", "Hôm nay"),
        "wStudyDesc": ("Study time and what is left to do today.", "오늘 공부한 시간과 남은 할 일.", "Thời gian học và việc còn lại hôm nay."),
        "wOverviewName": ("Overview", "한눈에 보기", "Tổng quan"),
        "wOverviewDesc": ("Your month, what is next, your week and your to-do lists on one page.", "이번 달, 다가오는 일, 이번 주와 할 일 목록을 한 페이지에.", "Tháng này, việc sắp tới, tuần này và danh sách việc cần làm trên một trang."),

        // Widgets: the to-do lists.
        "listToday": ("Today", "오늘", "Hôm nay"),
        "listTomorrow": ("Tomorrow", "내일", "Ngày mai"),
        "listWeek": ("This week", "이번 주", "Tuần này"),
        "listMonth": ("This month", "이번 달", "Tháng này"),
        "listYear": ("This year", "올해", "Năm nay"),
        "listUpcoming": ("Upcoming", "다가오는 일", "Sắp tới"),

        // Widgets: words inside them.
        "upcoming": ("Up next", "다가오는 일", "Việc sắp tới"),
        "allDay": ("all day", "종일", "cả ngày"),
        "allDayLong": ("All day", "종일", "Cả ngày"),
        "today": ("Today", "오늘", "Hôm nay"),
        "tomorrow": ("Tomorrow", "내일", "Ngày mai"),
        // "+3 more": no noun after the number, so no singular form.
        "more": ("+{n} more", "+{n}개 더", "+{n} việc nữa"),
        "nothingNext": ("Nothing coming up", "다가오는 일이 없어요", "Không có việc sắp tới"),
        "nothingToday": ("Nothing planned today", "오늘은 일정이 없어요", "Hôm nay không có kế hoạch"),
        "listEmpty": ("Nothing here", "할 일이 없어요", "Không có việc nào"),
        "allDone": ("All done", "모두 완료", "Xong hết rồi"),
        "todosLeft": ("{n} to-dos left", "할 일 {n}개 남음", "Còn {n} việc"),
        "todosLeftOne": ("{n} to-do left", "할 일 {n}개 남음", "Còn {n} việc"),
        "studied": ("Studied today", "오늘 공부", "Đã học hôm nay"),
        "goalOf": ("of {g}", "목표 {g}", "trên {g}"),
        "yearGone": ("{p}% of the year has gone", "올해의 {p}%가 지났어요", "{p}% năm đã trôi qua"),
        "daysLeft": ("{n} days left", "{n}일 남음", "còn {n} ngày"),
        "daysLeftOne": ("{n} day left", "{n}일 남음", "còn {n} ngày"),
        "openApp": ("Open the app to load your day", "앱을 열어 오늘을 불러오세요", "Mở ứng dụng để tải dữ liệu hôm nay"),
        "signIn": ("Sign in in the app", "앱에서 로그인하세요", "Đăng nhập trong ứng dụng"),
        "chooseList": ("List", "목록", "Danh sách"),

        // Widgets: the trip (the page's own wording where it has one).
        "wTripName": ("Today's plan", "오늘의 여행 일정", "Lịch trình hôm nay"),
        "wTripDesc": ("Today's stops on your trip, ticked off as you visit them.", "여행 중 오늘 갈 곳. 다녀온 곳은 바로 체크해요.", "Các điểm dừng hôm nay của chuyến đi, đánh dấu khi đã ghé."),
        "wCountName": ("Trip countdown", "여행 카운트다운", "Đếm ngược chuyến đi"),
        "wCountDesc": ("The days until your next trip, on its cover picture.", "다음 여행까지 남은 날을 표지 사진 위에.", "Số ngày đến chuyến đi tiếp theo, trên ảnh bìa."),
        "tripNone": ("No trip planned", "계획된 여행이 없어요", "Chưa có chuyến đi nào"),
        "tripStartsIn": ("Starts in {n} days", "{n}일 후 시작", "Bắt đầu sau {n} ngày"),
        "tripStartsInOne": ("Starts tomorrow", "내일 시작", "Bắt đầu ngày mai"),
        "tripDayOf": ("Day {n} of {total}", "{total}일 중 {n}일차", "Ngày {n}/{total}"),
        "tripEnded": ("This trip is over", "끝난 여행입니다", "Chuyến đi đã kết thúc"),
        "tripNext": ("Next", "다음", "Tiếp theo"),
        "tripDirections": ("Directions", "길찾기", "Chỉ đường"),
        "tripAllVisited": ("Everything planned for today is visited.", "오늘 계획한 곳을 모두 방문했습니다.", "Bạn đã ghé hết những nơi đã định cho hôm nay."),
        "tripNothingToday": ("Nothing is planned for today.", "오늘은 계획된 일정이 없습니다.", "Hôm nay chưa có kế hoạch nào."),
        "tripMarkVisited": ("Mark as visited", "방문함으로 표시", "Đánh dấu đã ghé"),
        "tripVisited": ("Visited", "방문함", "Đã ghé"),
        // Under the number on the round Lock Screen countdown.
        "tripDays": ("days", "일", "ngày"),
        "tripDaysOne": ("day", "일", "ngày"),
    ]

    /// Japanese, Simplified Chinese and Traditional Chinese, by the same keys.
    private static let more: [String: (String, String, String)] = [
        "ok": ("OK", "好", "好"),
        "cancel": ("キャンセル", "取消", "取消"),
        "offlineTitle": ("インターネットに接続されていません", "未连接到网络", "未連接網路"),
        "offlineBody": ("接続を確認して、もう一度お試しください。", "请检查网络连接后重试。", "請檢查網路連線後再試一次。"),
        "retry": ("再試行", "重试", "再試一次"),
        "lockTitle": ("ロック中", "已锁定", "已鎖定"),
        "unlock": ("ロックを解除", "解锁", "解鎖"),
        "lockReason": ("アプリのロックを解除します", "解锁应用", "解鎖 App"),
        "open": ("開く", "打开", "開啟"),
        "openInSafari": ("Safariで開く", "在 Safari 中打开", "在 Safari 中開啟"),
        "copyLink": ("リンクをコピー", "复制链接", "複製連結"),
        "share": ("共有", "分享", "分享"),
        "wUpNextName": ("次の予定", "即将到来", "即將到來"),
        "wUpNextDesc": ("今月とこれからの予定。", "本月和接下来的安排。", "本月和接下來的安排。"),
        "wWeekName": ("週", "本周", "本週"),
        "wWeekDesc": ("今週を1日ずつ。", "按天查看本周。", "按天查看本週。"),
        "wDayName": ("1日", "一天", "一天"),
        "wDayDesc": ("今日の予定とTo-doを順番に。", "按顺序显示今天的日程和待办。", "依序顯示今天的行程和待辦。"),
        "wMonthName": ("5週間", "五周", "五週"),
        "wMonthDesc": ("先週とその後の4週間。", "上周和之后的四周。", "上週和之後的四週。"),
        "wTodoName": ("To-do", "待办", "待辦"),
        "wTodoDesc": ("To-doリストを1つ表示します。", "显示一个待办清单。", "顯示一個待辦清單。"),
        "wYearName": ("年", "今年", "今年"),
        "wYearDesc": ("今年がどれだけ過ぎたか。", "今年已经过去了多少。", "今年已經過了多少。"),
        "wStudyName": ("今日", "今天", "今天"),
        "wStudyDesc": ("今日の勉強時間と残りのTo-do。", "今天的学习时间和剩下的待办。", "今天的學習時間和剩下的待辦。"),
        "wOverviewName": ("概要", "概览", "總覽"),
        "wOverviewDesc": ("今月、次の予定、今週、To-doリストを1ページに。", "本月、接下来的安排、本周和待办清单，一页看完。", "本月、接下來的安排、本週和待辦清單，一頁看完。"),
        "listToday": ("今日", "今天", "今天"),
        "listTomorrow": ("明日", "明天", "明天"),
        "listWeek": ("今週", "本周", "本週"),
        "listMonth": ("今月", "本月", "本月"),
        "listYear": ("今年", "今年", "今年"),
        "listUpcoming": ("これから", "即将到来", "即將到來"),
        "upcoming": ("次の予定", "即将到来", "即將到來"),
        "allDay": ("終日", "全天", "整天"),
        "allDayLong": ("終日", "全天", "整天"),
        "today": ("今日", "今天", "今天"),
        "tomorrow": ("明日", "明天", "明天"),
        "more": ("ほか{n}件", "还有 {n} 项", "還有 {n} 項"),
        "nothingNext": ("予定はありません", "暂无安排", "目前沒有安排"),
        "nothingToday": ("今日の予定はありません", "今天没有安排", "今天沒有安排"),
        "listEmpty": ("To-doはありません", "没有待办", "沒有待辦"),
        "allDone": ("すべて完了", "全部完成", "全部完成"),
        "todosLeft": ("残り{n}件", "还剩 {n} 项", "還剩 {n} 項"),
        "todosLeftOne": ("残り{n}件", "还剩 {n} 项", "還剩 {n} 項"),
        "studied": ("今日の勉強", "今天学习", "今天學習"),
        "goalOf": ("目標 {g}", "目标 {g}", "目標 {g}"),
        "yearGone": ("今年の{p}%が過ぎました", "今年已过去 {p}%", "今年已過了 {p}%"),
        "daysLeft": ("残り{n}日", "还剩 {n} 天", "還剩 {n} 天"),
        "daysLeftOne": ("残り{n}日", "还剩 {n} 天", "還剩 {n} 天"),
        "openApp": ("アプリを開いて今日の予定を読み込んでください", "打开应用以加载今天的内容", "打開 App 載入今天的內容"),
        "signIn": ("アプリでログインしてください", "请在应用中登录", "請在 App 中登入"),
        "chooseList": ("リスト", "清单", "清單"),
        "wTripName": ("今日の旅程", "今日行程", "今日行程"),
        "wTripDesc": ("旅行中の今日の行き先。訪れたらすぐにチェックできます。", "旅途中今天要去的地方，去过就打勾。", "旅程中今天要去的地方，去過就打勾。"),
        "wCountName": ("旅行カウントダウン", "旅行倒计时", "旅行倒數"),
        "wCountDesc": ("次の旅行までの日数を表紙写真の上に表示します。", "在封面照片上显示距下次旅行的天数。", "在封面照片上顯示距離下次旅行的天數。"),
        "tripNone": ("予定している旅行はありません", "没有计划中的旅行", "沒有計畫中的旅行"),
        "tripStartsIn": ("{n}日後に出発", "{n} 天后出发", "{n} 天後出發"),
        "tripStartsInOne": ("明日出発", "明天出发", "明天出發"),
        "tripDayOf": ("{total}日中{n}日目", "第 {n} 天，共 {total} 天", "第 {n} 天，共 {total} 天"),
        "tripEnded": ("この旅行は終了しました", "这次旅行已结束", "這趟旅行已結束"),
        "tripNext": ("次", "下一站", "下一站"),
        "tripDirections": ("経路", "路线", "路線"),
        "tripAllVisited": ("今日予定していた場所はすべて訪れました。", "今天计划的地方都去过了。", "今天計畫的地方都去過了。"),
        "tripNothingToday": ("今日の予定はありません。", "今天没有安排。", "今天沒有安排。"),
        "tripMarkVisited": ("訪問済みにする", "标记为已去过", "標記為已去過"),
        "tripVisited": ("訪問済み", "已去过", "已去過"),
        "tripDays": ("日", "天", "天"),
        "tripDaysOne": ("日", "天", "天"),
    ]
}
