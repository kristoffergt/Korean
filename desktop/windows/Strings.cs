using System.Globalization;

namespace Desk;

/// Words shown by the app, English and Korean, worded as the Mac's
/// (desktop/mac/Resources/Localizable.xcstrings). English is the key and
/// the fallback; Korean when Windows' display language is Korean.
internal static class Strings
{
    static readonly bool korean = CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "ko";

    static readonly Dictionary<string, string> ko = new()
    {
        ["Show calendar on desktop"] = "바탕화면에 캘린더 보이기",
        ["Show sticky notes"] = "스티커 메모 보기",
        ["New sticky note"] = "새 스티커 메모",
        ["Snap files to dates"] = "파일을 날짜에 맞추기",
        ["Sign in"] = "로그인",
        ["Open the site"] = "사이트 열기",
        ["Setup..."] = "설정 도우미...",
        ["Quit Desk"] = "Desk 종료",
        ["Desk is running"] = "Desk가 실행 중이에요",
        ["Turn on"] = "켜기",
        ["Cancel"] = "취소",
        ["Close"] = "닫기",
        ["OK"] = "확인",
        ["Save"] = "저장",
        ["Delete"] = "삭제",
        ["Undo"] = "실행 취소",
        ["Title"] = "제목",
        ["Date"] = "날짜",
        ["To-do"] = "할 일",
        ["Event"] = "일정",
        ["At a time"] = "시간 정하기",
        ["Done"] = "완료",
        ["Change this one on the site."] = "이 항목은 사이트에서 바꿔 주세요.",
        ["That could not be saved. Try again."] = "저장하지 못했어요. 다시 시도해 주세요.",
        ["Sign in from the taskbar first."] = "먼저 작업 표시줄에서 로그인해 주세요.",
        ["Deleted \"{0}\""] = "\"{0}\" 삭제함",
        ["Sticky note"] = "스티커 메모",
        ["More"] = "더 보기",
        ["Also show on the site and phone"] = "사이트와 휴대폰에도 보이기",
        ["Delete note"] = "메모 삭제",
        ["Note deleted"] = "메모를 삭제했어요",
        ["Yellow"] = "노랑",
        ["Pink"] = "분홍",
        ["Green"] = "초록",
        ["Blue"] = "파랑",
        ["Purple"] = "보라",
        ["Grey"] = "회색",
        ["Paper"] = "종이",
        ["Plain"] = "무지",
        ["Lined"] = "줄 노트",
        ["Grid"] = "모눈",
        ["Font"] = "글꼴",
        ["Rounded"] = "둥근 글꼴",
        ["Handwriting"] = "손글씨",
        ["Serif"] = "명조",
        ["Mono"] = "고정폭",
        ["Text size"] = "글자 크기",
        ["Small"] = "작게",
        ["Medium"] = "보통",
        ["Large"] = "크게",
        ["See-through"] = "반투명",
        ["Use as default for new notes"] = "새 메모의 기본 모양으로 쓰기",
        ["Fold"] = "접기",
        ["Unfold"] = "펼치기",
        ["Due today"] = "오늘 마감",
        ["A file you drop on a date moves into a free spot of that date, and the date shows its name. Desk moves only icons dropped on a date."] =
            "날짜 위에 놓은 파일은 그 날짜의 빈자리로 옮겨지고, 날짜에 파일 이름이 보여요. Desk는 날짜 위에 놓은 아이콘만 옮겨요.",
        ["Snapping needs Auto arrange icons switched off on the desktop."] = "아이콘을 날짜에 맞추려면 바탕화면의 '아이콘 자동 정렬'을 꺼야 해요.",
        ["Set up Desk"] = "Desk 설정하기",
        ["Signed in"] = "로그인됨",
        ["Continue"] = "계속",
        ["This month's dates under your desktop icons."] = "바탕화면 아이콘 아래에 이번 달 날짜가 보여요.",
        ["Notes on the desktop, saved to your account."] = "바탕화면의 메모가 계정에 저장돼요.",
        ["A file dropped on a date moves into it."] = "날짜 위에 놓은 파일이 그 날짜 칸으로 옮겨져요.",
    };

    public static string L(string key) => korean && ko.TryGetValue(key, out var v) ? v : key;
    public static string F(string key, params object[] args) => string.Format(CultureInfo.CurrentCulture, L(key), args);
}
