import Foundation

/// The app's and the widgets' own words, in the page's eleven languages. The
/// page's language decides (it is sent over the bridge and stored with the
/// widgets' data); before the page has said, the phone's own.
enum L10n {
    static let languages = ["en", "ko", "vi", "ja", "zh-hans", "zh-hant", "fr", "de", "es", "id", "ms"]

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
        case "fr": return Locale(identifier: "fr_FR")
        case "de": return Locale(identifier: "de_DE")
        case "es": return Locale(identifier: "es_ES")
        case "id": return Locale(identifier: "id_ID")
        case "ms": return Locale(identifier: "ms_MY")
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
        case "fr": return five[key]?.0 ?? row.0
        case "de": return five[key]?.1 ?? row.0
        case "es": return five[key]?.2 ?? row.0
        case "id": return five[key]?.3 ?? row.0
        case "ms": return five[key]?.4 ?? row.0
        default: return row.0
        }
    }

    /// A word with a number in it: `key` is the plural ("{n} days left"),
    /// `key + "One"` the singular, used for 1 (and for 0 in French, which
    /// counts zero as singular). English, French, German and Spanish inflect;
    /// the other languages have one form, the same text in both entries.
    static func count(_ key: String, _ n: Int, _ lang: String) -> String {
        let one = n == 1 || (n == 0 && lang.lowercased() == "fr")
        let form = one && table[key + "One"] != nil ? key + "One" : key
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
        // Widgets: classes, jobs and reading (MoreViews.swift).
        "wClassesName": ("Classes", "수업", "Lớp học"),
        "wClassesDesc": ("Your next class, today's classes and the week's timetable.", "다음 수업, 오늘 수업, 이번 주 시간표.", "Lớp tiếp theo, các lớp hôm nay và thời khóa biểu tuần này."),
        "wJobsName": ("Jobs", "구직", "Xin việc"),
        "wJobsDesc": ("Where your applications stand, or the CDC postings that close soonest.", "지원 현황, 또는 곧 마감되는 CDC 공고.", "Tình trạng hồ sơ ứng tuyển, hoặc các tin CDC sắp hết hạn."),
        "wReadingName": ("Reading", "독서", "Đọc sách"),
        "wReadingDesc": ("The books you are reading and how far you have come.", "읽고 있는 책과 얼마나 읽었는지.", "Những cuốn sách bạn đang đọc và đã đọc được bao nhiêu."),
        "classNext": ("Next class", "다음 수업", "Lớp tiếp theo"),
        "classNow": ("Now", "수업 중", "Đang học"),
        "classUntil": ("Until {t}", "{t}까지", "Đến {t}"),
        "classInMin": ("In {n} min", "{n}분 후", "{n} phút nữa"),
        "classInMinOne": ("In {n} min", "{n}분 후", "{n} phút nữa"),
        "classesNone": ("No classes this week", "이번 주에는 수업이 없어요", "Tuần này không có lớp"),
        "classesBegin": ("Classes start {d}", "{d}에 수업이 시작돼요", "Lớp học bắt đầu {d}"),
        "classesWeek": ("This week", "이번 주", "Tuần này"),
        "classesNextWeek": ("Next week", "다음 주", "Tuần sau"),
        "examMid": ("Midterm", "중간고사", "Giữa kỳ"),
        "examFin": ("Final", "기말고사", "Cuối kỳ"),
        "jobsTitle": ("Applications", "지원 현황", "Hồ sơ ứng tuyển"),
        "jobsActive": ("active", "진행 중", "đang chờ"),
        "jobsNone": ("No applications yet", "아직 지원한 곳이 없어요", "Chưa có hồ sơ nào"),
        "jobApplied": ("Applied", "지원함", "Đã nộp"),
        "jobInterview": ("Interview", "면접", "Phỏng vấn"),
        "jobAssignment": ("Assignment", "과제", "Bài tập"),
        "jobOffer": ("Offer", "합격", "Trúng tuyển"),
        "jobRejected": ("Rejected", "불합격", "Bị từ chối"),
        "boardTitle": ("Closing soon", "곧 마감", "Sắp hết hạn"),
        "boardNone": ("Nothing closing soon", "곧 마감되는 공고가 없어요", "Không có tin nào sắp hết hạn"),
        "boardOff": ("The job board is part of the Yonsei workspace.", "채용 게시판은 연세 워크스페이스에 있어요.", "Bảng tuyển dụng nằm trong không gian Yonsei."),
        "closesToday": ("Closes today", "오늘 마감", "Hết hạn hôm nay"),
        "closesTomorrow": ("Closes tomorrow", "내일 마감", "Hết hạn ngày mai"),
        "closesIn": ("Closes in {n} days", "{n}일 후 마감", "Hết hạn sau {n} ngày"),
        "inDays": ("{n} days", "{n}일", "{n} ngày"),
        "readingTitle": ("Reading", "읽는 중", "Đang đọc"),
        "readingNone": ("No book on the go", "읽고 있는 책이 없어요", "Không có cuốn sách nào đang đọc"),
        "pageOf": ("p. {p} of {n}", "{n}쪽 중 {p}쪽", "Trang {p}/{n}"),
        "pageAt": ("p. {p}", "{p}쪽", "Trang {p}"),
        "booksYear": ("{n} books finished this year", "올해 {n}권 완독", "Đã đọc xong {n} cuốn năm nay"),
        "booksYearOne": ("{n} book finished this year", "올해 {n}권 완독", "Đã đọc xong {n} cuốn năm nay"),
        "booksQueue": ("{n} to read", "읽을 책 {n}권", "{n} cuốn chờ đọc"),
        // The lock screen picture (LockScreenPicture.swift).
        "lockTrip": ("Trip", "여행", "Chuyến đi"),
        "lockDeadline": ("Next deadline", "다음 마감", "Hạn chót tiếp theo"),
        "lockEvents": ("Upcoming events", "다가오는 일정", "Sự kiện sắp tới"),
        "lockStudyWeek": ("Studied this week", "이번 주 공부", "Đã học tuần này"),
        "lockNoCountdown": ("Nothing to count down to", "카운트다운할 일이 없어요", "Không có gì để đếm ngược"),
        "lockTopikNone": ("No TOPIK date yet", "아직 TOPIK 일정이 없어요", "Chưa có lịch thi TOPIK"),
        "lockTestDay": ("Test day", "시험일", "Ngày thi"),
        "topikNth": ("TOPIK {n}", "제{n}회 TOPIK", "TOPIK lần {n}"),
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
        "wDayDesc": ("今日の予定とToDoを順番に。", "按顺序显示今天的日程和待办。", "依序顯示今天的行程和待辦。"),
        "wMonthName": ("5週間", "五周", "五週"),
        "wMonthDesc": ("先週とその後の4週間。", "上周和之后的四周。", "上週和之後的四週。"),
        "wTodoName": ("ToDo", "待办", "待辦"),
        "wTodoDesc": ("ToDoリストを1つ表示します。", "显示一个待办清单。", "顯示一個待辦清單。"),
        "wYearName": ("年", "今年", "今年"),
        "wYearDesc": ("今年がどれだけ過ぎたか。", "今年已经过去了多少。", "今年已經過了多少。"),
        "wStudyName": ("今日", "今天", "今天"),
        "wStudyDesc": ("今日の勉強時間と残りのToDo。", "今天的学习时间和剩下的待办。", "今天的學習時間和剩下的待辦。"),
        "wOverviewName": ("概要", "概览", "總覽"),
        "wOverviewDesc": ("今月、次の予定、今週、ToDoリストを1ページに。", "本月、接下来的安排、本周和待办清单，一页看完。", "本月、接下來的安排、本週和待辦清單，一頁看完。"),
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
        "listEmpty": ("ToDoはありません", "没有待办", "沒有待辦"),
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
        "wClassesName": ("授業", "课程", "課程"),
        "wClassesDesc": ("次の授業、今日の授業、今週の時間割。", "下一节课、今天的课和本周课表。", "下一堂課、今天的課和本週課表。"),
        "wJobsName": ("就活", "求职", "求職"),
        "wJobsDesc": ("応募の状況、または締め切りが近いCDCの求人。", "申请进展，或即将截止的 CDC 招聘。", "申請進度，或即將截止的 CDC 職缺。"),
        "wReadingName": ("読書", "阅读", "閱讀"),
        "wReadingDesc": ("読んでいる本と、どこまで読んだか。", "正在读的书和读到了哪里。", "正在讀的書和讀到哪裡了。"),
        "classNext": ("次の授業", "下一节课", "下一堂課"),
        "classNow": ("授業中", "上课中", "上課中"),
        "classUntil": ("{t}まで", "到 {t}", "到 {t}"),
        "classInMin": ("{n}分後", "{n} 分钟后", "{n} 分鐘後"),
        "classInMinOne": ("{n}分後", "{n} 分钟后", "{n} 分鐘後"),
        "classesNone": ("今週は授業がありません", "本周没有课", "本週沒有課"),
        "classesBegin": ("{d}から授業が始まります", "{d}开始上课", "{d}開始上課"),
        "classesWeek": ("今週", "本周", "本週"),
        "classesNextWeek": ("来週", "下周", "下週"),
        "examMid": ("中間試験", "期中", "期中考"),
        "examFin": ("期末試験", "期末", "期末考"),
        "jobsTitle": ("応募状況", "申请进展", "申請進度"),
        "jobsActive": ("進行中", "进行中", "進行中"),
        "jobsNone": ("まだ応募はありません", "还没有申请", "還沒有申請"),
        "jobApplied": ("応募済み", "已申请", "已申請"),
        "jobInterview": ("面接", "面试", "面試"),
        "jobAssignment": ("課題", "作业", "作業"),
        "jobOffer": ("内定", "录用", "錄取"),
        "jobRejected": ("不採用", "未通过", "未錄取"),
        "boardTitle": ("締め切り間近", "即将截止", "即將截止"),
        "boardNone": ("締め切り間近の求人はありません", "没有即将截止的招聘", "沒有即將截止的職缺"),
        "boardOff": ("求人掲示板は延世のワークスペースにあります。", "招聘看板在延世工作区里。", "徵才看板在延世工作區裡。"),
        "closesToday": ("今日締め切り", "今天截止", "今天截止"),
        "closesTomorrow": ("明日締め切り", "明天截止", "明天截止"),
        "closesIn": ("{n}日後に締め切り", "{n} 天后截止", "{n} 天後截止"),
        "inDays": ("{n}日", "{n} 天", "{n} 天"),
        "readingTitle": ("読書中", "在读", "閱讀中"),
        "readingNone": ("読んでいる本はありません", "没有正在读的书", "沒有正在讀的書"),
        "pageOf": ("{n}ページ中{p}ページ", "第 {p} 页，共 {n} 页", "第 {p} 頁，共 {n} 頁"),
        "pageAt": ("{p}ページ", "第 {p} 页", "第 {p} 頁"),
        "booksYear": ("今年{n}冊読了", "今年读完 {n} 本", "今年讀完 {n} 本"),
        "booksYearOne": ("今年{n}冊読了", "今年读完 {n} 本", "今年讀完 {n} 本"),
        "booksQueue": ("積読{n}冊", "待读 {n} 本", "待讀 {n} 本"),
        // The lock screen picture (LockScreenPicture.swift).
        "lockTrip": ("旅行", "旅行", "旅行"),
        "lockDeadline": ("次の締め切り", "下一个截止", "下一個截止"),
        "lockEvents": ("今後の予定", "即将到来的日程", "即將到來的行程"),
        "lockStudyWeek": ("今週の勉強", "本周学习", "本週學習"),
        "lockNoCountdown": ("カウントダウンするものはありません", "暂时没有倒计时", "暫時沒有倒數"),
        "lockTopikNone": ("TOPIKの日程はまだありません", "还没有 TOPIK 日期", "還沒有 TOPIK 日期"),
        "lockTestDay": ("試験日", "考试日", "考試日"),
        "topikNth": ("第{n}回TOPIK", "第{n}届 TOPIK", "第{n}屆 TOPIK"),
    ]

    /// French, German, Spanish, Indonesian and Malay, by the same keys (10 Dec).
    private static let five: [String: (String, String, String, String, String)] = [
        "ok": ("OK", "OK", "Aceptar", "OK", "OK"),
        "cancel": ("Annuler", "Abbrechen", "Cancelar", "Batal", "Batal"),
        "offlineTitle": ("Vous êtes hors ligne", "Du bist offline", "Estás sin conexión", "Anda sedang offline", "Anda di luar talian"),
        "offlineBody": ("Vérifiez votre connexion et réessayez.", "Überprüfe deine Verbindung und versuche es erneut.", "Revisa tu conexión y vuelve a intentarlo.", "Periksa koneksi Anda, lalu coba lagi.", "Semak sambungan anda dan cuba lagi."),
        "retry": ("Réessayer", "Erneut versuchen", "Reintentar", "Coba lagi", "Cuba lagi"),
        "lockTitle": ("Verrouillé", "Gesperrt", "Bloqueado", "Terkunci", "Dikunci"),
        "unlock": ("Déverrouiller", "Entsperren", "Desbloquear", "Buka kunci", "Buka kunci"),
        "lockReason": ("Déverrouiller l'app", "App entsperren", "Desbloquear la app", "Buka kunci aplikasi", "Buka kunci apl"),
        "open": ("Ouvrir", "Öffnen", "Abrir", "Buka", "Buka"),
        "openInSafari": ("Ouvrir dans Safari", "In Safari öffnen", "Abrir en Safari", "Buka di Safari", "Buka dalam Safari"),
        "copyLink": ("Copier le lien", "Link kopieren", "Copiar enlace", "Salin tautan", "Salin pautan"),
        "share": ("Partager", "Teilen", "Compartir", "Bagikan", "Kongsi"),
        "wUpNextName": ("À suivre", "Als Nächstes", "A continuación", "Berikutnya", "Seterusnya"),
        "wUpNextDesc": ("Ce mois-ci et ce qui vous attend.", "Dieser Monat und was bald ansteht.", "Este mes y lo que viene.", "Bulan ini dan yang akan datang.", "Bulan ini dan apa yang akan datang."),
        "wWeekName": ("Semaine", "Woche", "Semana", "Minggu", "Minggu"),
        "wWeekDesc": ("Votre semaine, jour par jour.", "Deine Woche, Tag für Tag.", "Tu semana, día a día.", "Minggu Anda, hari demi hari.", "Minggu anda, hari demi hari."),
        "wDayName": ("Jour", "Tag", "Día", "Hari", "Hari"),
        "wDayDesc": ("Les événements et tâches du jour, dans l'ordre.", "Heutige Termine und Aufgaben der Reihe nach.", "Los eventos y tareas de hoy, en orden.", "Acara dan tugas hari ini secara berurutan.", "Acara dan tugasan hari ini mengikut urutan."),
        "wMonthName": ("Cinq semaines", "Fünf Wochen", "Cinco semanas", "Lima minggu", "Lima minggu"),
        "wMonthDesc": ("La semaine dernière et les quatre suivantes.", "Letzte Woche und die vier danach.", "La semana pasada y las cuatro siguientes.", "Minggu lalu dan empat minggu berikutnya.", "Minggu lalu dan empat minggu seterusnya."),
        "wTodoName": ("Tâches", "Aufgaben", "Tareas", "Tugas", "Tugasan"),
        "wTodoDesc": ("Une de vos listes de tâches.", "Eine deiner Aufgabenlisten.", "Una de tus listas de tareas.", "Salah satu daftar tugas Anda.", "Salah satu senarai tugasan anda."),
        "wYearName": ("Année", "Jahr", "Año", "Tahun", "Tahun"),
        "wYearDesc": ("La part de l'année déjà écoulée.", "Wie viel vom Jahr schon vorbei ist.", "Cuánto del año ha pasado ya.", "Berapa persen tahun ini sudah berlalu.", "Berapa peratus tahun ini sudah berlalu."),
        "wStudyName": ("Aujourd'hui", "Heute", "Hoy", "Hari ini", "Hari ini"),
        "wStudyDesc": ("Votre temps d'étude et ce qu'il reste à faire aujourd'hui.", "Deine Lernzeit und was heute noch zu tun ist.", "Tu tiempo de estudio y lo que te queda por hacer hoy.", "Waktu belajar dan sisa tugas hari ini.", "Masa belajar dan baki tugasan hari ini."),
        "wOverviewName": ("Vue d'ensemble", "Übersicht", "Resumen", "Ringkasan", "Ringkasan"),
        "wOverviewDesc": ("Votre mois, ce qui vous attend, votre semaine et vos listes de tâches sur une seule page.", "Dein Monat, was als Nächstes kommt, deine Woche und deine Aufgabenlisten auf einen Blick.", "Tu mes, lo que viene, tu semana y tus listas de tareas en una sola página.", "Bulan Anda, yang berikutnya, minggu Anda, dan daftar tugas dalam satu halaman.", "Bulan anda, yang seterusnya, minggu anda dan senarai tugasan dalam satu halaman."),
        "listToday": ("Aujourd'hui", "Heute", "Hoy", "Hari ini", "Hari ini"),
        "listTomorrow": ("Demain", "Morgen", "Mañana", "Besok", "Esok"),
        "listWeek": ("Cette semaine", "Diese Woche", "Esta semana", "Minggu ini", "Minggu ini"),
        "listMonth": ("Ce mois-ci", "Dieser Monat", "Este mes", "Bulan ini", "Bulan ini"),
        "listYear": ("Cette année", "Dieses Jahr", "Este año", "Tahun ini", "Tahun ini"),
        "listUpcoming": ("À venir", "Demnächst", "Próximamente", "Mendatang", "Akan datang"),
        "upcoming": ("À suivre", "Als Nächstes", "A continuación", "Berikutnya", "Seterusnya"),
        "allDay": ("toute la journée", "ganztägig", "todo el día", "sepanjang hari", "sepanjang hari"),
        "allDayLong": ("Toute la journée", "Ganztägig", "Todo el día", "Sepanjang hari", "Sepanjang hari"),
        "today": ("Aujourd'hui", "Heute", "Hoy", "Hari ini", "Hari ini"),
        "tomorrow": ("Demain", "Morgen", "Mañana", "Besok", "Esok"),
        "more": ("+{n} autres", "+{n} weitere", "+{n} más", "+{n} lainnya", "+{n} lagi"),
        "nothingNext": ("Rien à venir", "Nichts steht an", "Nada a la vista", "Belum ada agenda", "Tiada acara akan datang"),
        "nothingToday": ("Rien de prévu aujourd'hui", "Heute nichts geplant", "Nada previsto para hoy", "Tidak ada rencana hari ini", "Tiada rancangan hari ini"),
        "listEmpty": ("Rien ici", "Nichts hier", "No hay nada", "Belum ada apa-apa", "Tiada apa-apa di sini"),
        "allDone": ("Tout est fait", "Alles erledigt", "Todo hecho", "Semua selesai", "Semua selesai"),
        "todosLeft": ("Encore {n} tâches", "Noch {n} Aufgaben", "Quedan {n} tareas", "{n} tugas lagi", "{n} tugasan lagi"),
        "todosLeftOne": ("Encore {n} tâche", "Noch {n} Aufgabe", "Queda {n} tarea", "{n} tugas lagi", "{n} tugasan lagi"),
        "studied": ("Étudié aujourd'hui", "Heute gelernt", "Estudiado hoy", "Belajar hari ini", "Belajar hari ini"),
        "goalOf": ("sur {g}", "von {g}", "de {g}", "dari {g}", "daripada {g}"),
        "yearGone": ("Année écoulée à {p} %", "{p} % des Jahres vorbei", "Ha pasado el {p} % del año", "{p}% tahun ini sudah berlalu", "{p}% tahun ini sudah berlalu"),
        "daysLeft": ("{n} jours restants", "Noch {n} Tage", "Quedan {n} días", "{n} hari lagi", "{n} hari lagi"),
        "daysLeftOne": ("{n} jour restant", "Noch {n} Tag", "Queda {n} día", "{n} hari lagi", "{n} hari lagi"),
        "openApp": ("Ouvrez l'app pour charger votre journée", "Öffne die App, um deinen Tag zu laden", "Abre la app para cargar tu día", "Buka aplikasi untuk memuat agenda Anda", "Buka apl untuk memuatkan jadual anda"),
        "signIn": ("Connectez-vous dans l'app", "Melde dich in der App an", "Inicia sesión en la app", "Masuk di aplikasi", "Log masuk dalam apl"),
        "chooseList": ("Liste", "Liste", "Lista", "Daftar", "Senarai"),
        "wTripName": ("Programme du jour", "Plan für heute", "El plan de hoy", "Rencana hari ini", "Rancangan hari ini"),
        "wTripDesc": ("Les étapes du jour, cochées au fil des visites.", "Die heutigen Stopps deiner Reise, abgehakt, sobald du dort warst.", "Las paradas de hoy en tu viaje, marcadas a medida que las visitas.", "Persinggahan hari ini di perjalanan Anda, dicentang saat dikunjungi.", "Persinggahan hari ini dalam perjalanan anda, ditanda apabila dilawati."),
        "wCountName": ("Avant le départ", "Reise-Countdown", "Cuenta atrás", "Hitung mundur", "Kiraan detik"),
        "wCountDesc": ("Les jours avant votre prochain voyage, sur son image de couverture.", "Die Tage bis zu deiner nächsten Reise, auf ihrem Titelbild.", "Los días que faltan para tu próximo viaje, sobre su imagen de portada.", "Hari menuju perjalanan berikutnya, di atas foto sampulnya.", "Hari menjelang perjalanan seterusnya, di atas gambar muka depannya."),
        "tripNone": ("Aucun voyage prévu", "Keine Reise geplant", "No hay viajes previstos", "Belum ada perjalanan", "Tiada perjalanan dirancang"),
        "tripStartsIn": ("Départ dans {n} jours", "Beginnt in {n} Tagen", "Empieza en {n} días", "Mulai dalam {n} hari", "Bermula dalam {n} hari"),
        "tripStartsInOne": ("Départ demain", "Beginnt morgen", "Empieza mañana", "Mulai besok", "Bermula esok"),
        "tripDayOf": ("Jour {n} sur {total}", "Tag {n} von {total}", "Día {n} de {total}", "Hari {n} dari {total}", "Hari {n} daripada {total}"),
        "tripEnded": ("Ce voyage est terminé", "Diese Reise ist vorbei", "Este viaje ha terminado", "Perjalanan ini sudah selesai", "Perjalanan ini sudah tamat"),
        "tripNext": ("Ensuite", "Als Nächstes", "Siguiente", "Berikutnya", "Seterusnya"),
        "tripDirections": ("Itinéraire", "Route", "Cómo llegar", "Rute", "Arah"),
        "tripAllVisited": ("Tout ce qui était prévu aujourd'hui a été visité.", "Alle Stopps für heute sind besucht.", "Ya has visitado todo lo previsto para hoy.", "Semua rencana hari ini sudah dikunjungi.", "Semua rancangan hari ini sudah dilawati."),
        "tripNothingToday": ("Rien de prévu aujourd'hui.", "Für heute ist nichts geplant.", "No hay nada previsto para hoy.", "Tidak ada rencana hari ini.", "Tiada rancangan untuk hari ini."),
        "tripMarkVisited": ("Marquer comme visité", "Als besucht markieren", "Marcar como visitado", "Tandai sudah dikunjungi", "Tanda sebagai dilawati"),
        "tripVisited": ("Visité", "Besucht", "Visitado", "Sudah dikunjungi", "Dilawati"),
        "tripDays": ("jours", "Tage", "días", "hari", "hari"),
        "tripDaysOne": ("jour", "Tag", "día", "hari", "hari"),
        "wClassesName": ("Cours", "Kurse", "Clases", "Kelas", "Kelas"),
        "wClassesDesc": ("Votre prochain cours, ceux du jour et l'emploi du temps de la semaine.", "Dein nächster Kurs, die Kurse von heute und der Wochenplan.", "Tu próxima clase, las de hoy y el horario de la semana.", "Kelas berikutnya, kelas hari ini, dan jadwal minggu ini.", "Kelas seterusnya, kelas hari ini dan jadual minggu ini."),
        "wJobsName": ("Emplois", "Jobs", "Empleos", "Pekerjaan", "Kerjaya"),
        "wJobsDesc": ("Où en sont vos candidatures, ou les offres du CDC qui expirent en premier.", "Wo deine Bewerbungen stehen oder die CDC-Stellen, die am frühesten enden.", "Cómo van tus candidaturas o las ofertas del CDC que cierran antes.", "Status lamaran Anda, atau lowongan CDC yang paling cepat ditutup.", "Status permohonan anda, atau jawatan kosong CDC yang paling hampir tutup."),
        "wReadingName": ("Lecture", "Lesen", "Lectura", "Bacaan", "Bacaan"),
        "wReadingDesc": ("Les livres que vous lisez et où vous en êtes.", "Die Bücher, die du gerade liest, und wie weit du bist.", "Los libros que estás leyendo y cuánto llevas.", "Buku yang sedang Anda baca dan progresnya.", "Buku yang sedang anda baca dan sejauh mana anda sudah sampai."),
        "classNext": ("Prochain cours", "Nächster Kurs", "Próxima clase", "Kelas berikutnya", "Kelas seterusnya"),
        "classNow": ("Maintenant", "Jetzt", "Ahora", "Sekarang", "Sekarang"),
        "classUntil": ("Jusqu'à {t}", "Bis {t}", "Hasta las {t}", "Sampai {t}", "Hingga {t}"),
        "classInMin": ("Dans {n} min", "In {n} Min.", "En {n} min", "{n} menit lagi", "{n} minit lagi"),
        "classInMinOne": ("Dans {n} min", "In {n} Min.", "En {n} min", "{n} menit lagi", "{n} minit lagi"),
        "classesNone": ("Aucun cours cette semaine", "Diese Woche keine Kurse", "No hay clases esta semana", "Tidak ada kelas minggu ini", "Tiada kelas minggu ini"),
        "classesBegin": ("Début des cours le {d}", "Kurse ab {d}", "Las clases empiezan el {d}", "Kelas mulai {d}", "Kelas bermula {d}"),
        "classesWeek": ("Cette semaine", "Diese Woche", "Esta semana", "Minggu ini", "Minggu ini"),
        "classesNextWeek": ("Semaine prochaine", "Nächste Woche", "Semana que viene", "Minggu depan", "Minggu depan"),
        "examMid": ("Partiel", "Zwischenprüfung", "Parcial", "UTS", "Ujian pertengahan"),
        "examFin": ("Examen final", "Abschlussprüfung", "Final", "UAS", "Peperiksaan akhir"),
        "jobsTitle": ("Candidatures", "Bewerbungen", "Candidaturas", "Lamaran", "Permohonan"),
        "jobsActive": ("en cours", "aktiv", "activas", "aktif", "aktif"),
        "jobsNone": ("Aucune candidature", "Noch keine Bewerbungen", "Aún no hay candidaturas", "Belum ada lamaran", "Belum ada permohonan"),
        "jobApplied": ("Envoyée", "Beworben", "Enviada", "Terkirim", "Dimohon"),
        "jobInterview": ("Entretien", "Vorstellungsgespräch", "Entrevista", "Wawancara", "Temu duga"),
        "jobAssignment": ("Test pratique", "Aufgabe", "Prueba práctica", "Tugas seleksi", "Tugasan penilaian"),
        "jobOffer": ("Offre", "Angebot", "Oferta", "Tawaran", "Tawaran"),
        "jobRejected": ("Refusée", "Abgelehnt", "Rechazada", "Ditolak", "Ditolak"),
        "boardTitle": ("Date limite proche", "Endet bald", "Cierran pronto", "Segera ditutup", "Hampir tutup"),
        "boardNone": ("Aucune date limite proche", "Nichts endet bald", "Nada cierra pronto", "Tidak ada yang segera ditutup", "Tiada yang hampir tutup"),
        "boardOff": ("Les offres d'emploi font partie de l'espace Yonsei.", "Die Jobbörse gehört zum Yonsei-Bereich.", "La bolsa de empleo forma parte del espacio de Yonsei.", "Papan lowongan ada di ruang kerja Yonsei.", "Papan jawatan ada dalam ruang kerja Yonsei."),
        "closesToday": ("Clôture aujourd'hui", "Endet heute", "Cierra hoy", "Tutup hari ini", "Tutup hari ini"),
        "closesTomorrow": ("Clôture demain", "Endet morgen", "Cierra mañana", "Tutup besok", "Tutup esok"),
        "closesIn": ("Clôture dans {n} jours", "Endet in {n} Tagen", "Cierra en {n} días", "Tutup dalam {n} hari", "Tutup dalam {n} hari"),
        "inDays": ("{n} jours", "{n} Tage", "{n} días", "{n} hari", "{n} hari"),
        "readingTitle": ("Lecture", "Lesen", "Lectura", "Bacaan", "Bacaan"),
        "readingNone": ("Aucun livre en cours", "Gerade kein Buch", "Ningún libro en curso", "Belum ada bacaan", "Tiada buku sedang dibaca"),
        "pageOf": ("p. {p} sur {n}", "S. {p} von {n}", "pág. {p} de {n}", "hlm. {p} dari {n}", "hlm. {p} daripada {n}"),
        "pageAt": ("p. {p}", "S. {p}", "pág. {p}", "hlm. {p}", "hlm. {p}"),
        "booksYear": ("{n} livres terminés cette année", "{n} Bücher dieses Jahr gelesen", "{n} libros terminados este año", "{n} buku selesai tahun ini", "{n} buku selesai tahun ini"),
        "booksYearOne": ("{n} livre terminé cette année", "{n} Buch dieses Jahr gelesen", "{n} libro terminado este año", "{n} buku selesai tahun ini", "{n} buku selesai tahun ini"),
        "booksQueue": ("{n} à lire", "{n} noch zu lesen", "{n} por leer", "{n} belum dibaca", "{n} belum dibaca"),
        // The lock screen picture (LockScreenPicture.swift).
        "lockTrip": ("Voyage", "Reise", "Viaje", "Perjalanan", "Perjalanan"),
        "lockDeadline": ("Prochaine échéance", "Nächste Frist", "Próxima fecha límite", "Tenggat berikutnya", "Tarikh akhir seterusnya"),
        "lockEvents": ("Événements à venir", "Anstehende Termine", "Próximos eventos", "Acara mendatang", "Acara akan datang"),
        "lockStudyWeek": ("Étudié cette semaine", "Diese Woche gelernt", "Estudiado esta semana", "Belajar minggu ini", "Belajar minggu ini"),
        "lockNoCountdown": ("Rien à décompter", "Nichts zum Herunterzählen", "Nada que contar", "Belum ada hitung mundur", "Tiada kiraan detik"),
        "lockTopikNone": ("Pas encore de date de TOPIK", "Noch kein TOPIK-Termin", "Aún no hay fecha de TOPIK", "Belum ada jadwal TOPIK", "Belum ada tarikh TOPIK"),
        "lockTestDay": ("Jour de l'examen", "Prüfungstag", "Día del examen", "Hari ujian", "Hari ujian"),
        "topikNth": ("TOPIK {n}", "TOPIK {n}", "TOPIK {n}", "TOPIK {n}", "TOPIK {n}"),
    ]
}
