using System.Globalization;

namespace Desk;

/// Words shown by the app, worded as the Mac's
/// (desktop/mac/Resources/Localizable.xcstrings). English is the key and
/// the fallback; Korean when Windows' display language is Korean, and the
/// newer words (eleven) in all the site's languages.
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

    /// Windows' display language among the site's eleven (en when none).
    static readonly string lang = Pick();
    static readonly string[] order = { "ko", "ja", "vi", "zh-Hans", "zh-Hant", "fr", "de", "es", "id", "ms" };

    static string Pick()
    {
        var c = CultureInfo.CurrentUICulture;
        var two = c.TwoLetterISOLanguageName;
        if (two == "zh")
        {
            var n = c.Name;
            return n.Contains("Hant") || n.EndsWith("TW") || n.EndsWith("HK") || n.EndsWith("MO") ? "zh-Hant" : "zh-Hans";
        }
        return Array.IndexOf(order, two) >= 0 ? two : "en";
    }

    /// The widgets' and Open at login's words, in all eleven (order above).
    static readonly Dictionary<string, string[]> eleven = new()
    {
        ["Open at login"] = new[] { "로그인할 때 열기", "ログイン時に開く", "Mở khi đăng nhập", "登录时打开", "登入時開啟", "Ouvrir à l'ouverture de session", "Beim Anmelden öffnen", "Abrir al iniciar sesión", "Buka saat masuk", "Buka semasa log masuk" },
        ["Desk starts when you sign in to Windows."] = new[] { "Windows에 로그인하면 Desk가 켜져요.", "WindowsにサインインするとDeskが起動します。", "Desk tự mở khi bạn đăng nhập Windows.", "登录 Windows 时，Desk 会自动打开。", "登入 Windows 時，Desk 會自動開啟。", "Desk démarre quand vous ouvrez une session Windows.", "Desk startet, wenn du dich bei Windows anmeldest.", "Desk se abre al iniciar sesión en Windows.", "Desk terbuka saat Anda masuk ke Windows.", "Desk dibuka apabila anda log masuk ke Windows." },
        ["Widgets"] = new[] { "위젯", "ウィジェット", "Tiện ích", "小组件", "小工具", "Widgets", "Widgets", "Widgets", "Widget", "Widget" },
        ["Size"] = new[] { "크기", "サイズ", "Kích thước", "大小", "大小", "Taille", "Größe", "Tamaño", "Ukuran", "Saiz" },
        ["Small"] = new[] { "작게", "小", "Nhỏ", "小", "小", "Petit", "Klein", "Pequeño", "Kecil", "Kecil" },
        ["Medium"] = new[] { "중간", "中", "Vừa", "中", "中", "Moyen", "Mittel", "Mediano", "Sedang", "Sederhana" },
        ["Large"] = new[] { "크게", "大", "Lớn", "大", "大", "Grand", "Groß", "Grande", "Besar", "Besar" },
        ["Where it sits"] = new[] { "놓는 위치", "置く場所", "Vị trí", "位置", "位置", "Emplacement", "Position", "Posición", "Posisi", "Kedudukan" },
        ["Behind icons"] = new[] { "아이콘 뒤", "アイコンの後ろ", "Sau biểu tượng", "图标后面", "圖示後面", "Derrière les icônes", "Hinter den Symbolen", "Detrás de los iconos", "Di belakang ikon", "Di belakang ikon" },
        ["In front of icons"] = new[] { "아이콘 앞", "アイコンの前", "Trước biểu tượng", "图标前面", "圖示前面", "Devant les icônes", "Vor den Symbolen", "Delante de los iconos", "Di depan ikon", "Di hadapan ikon" },
        ["Above windows"] = new[] { "창 위", "ウインドウの上", "Trên cửa sổ", "窗口上方", "視窗上方", "Au-dessus des fenêtres", "Über den Fenstern", "Sobre las ventanas", "Di atas jendela", "Di atas tetingkap" },
        ["Look"] = new[] { "모양", "見た目", "Giao diện", "外观", "外觀", "Apparence", "Aussehen", "Aspecto", "Tampilan", "Rupa" },
        ["Glass"] = new[] { "유리", "ガラス", "Kính", "玻璃", "玻璃", "Verre", "Glas", "Cristal", "Kaca", "Kaca" },
        ["Paper"] = new[] { "종이", "紙", "Giấy", "纸张", "紙張", "Papier", "Papier", "Papel", "Kertas", "Kertas" },
        ["Minimal"] = new[] { "미니멀", "ミニマル", "Tối giản", "极简", "極簡", "Minimal", "Schlicht", "Mínimo", "Minimal", "Minimal" },
        ["See-through"] = new[] { "투명도", "透明度", "Độ trong suốt", "透明度", "透明度", "Transparence", "Transparenz", "Transparencia", "Transparansi", "Lutsinar" },
        ["List"] = new[] { "목록", "リスト", "Danh sách", "列表", "列表", "Liste", "Liste", "Lista", "Daftar", "Senarai" },
        ["Hide this widget"] = new[] { "이 위젯 숨기기", "このウィジェットを隠す", "Ẩn tiện ích này", "隐藏此小组件", "隱藏此小工具", "Masquer ce widget", "Dieses Widget ausblenden", "Ocultar este widget", "Sembunyikan widget ini", "Sembunyikan widget ini" },
        ["Sign in from the taskbar."] = new[] { "작업 표시줄에서 로그인해 주세요.", "タスクバーからサインインしてください。", "Hãy đăng nhập từ thanh tác vụ.", "请从任务栏登录。", "請從工作列登入。", "Connectez-vous depuis la barre des tâches.", "Melde dich über die Taskleiste an.", "Inicia sesión desde la barra de tareas.", "Masuk lewat bilah tugas.", "Log masuk melalui bar tugas." },
    };

    public static string L(string key)
    {
        if (korean && ko.TryGetValue(key, out var v)) return v;
        var i = Array.IndexOf(order, lang);
        return i >= 0 && eleven.TryGetValue(key, out var row) ? row[i] : key;
    }
    public static string F(string key, params object[] args) => string.Format(CultureInfo.CurrentCulture, L(key), args);
}
