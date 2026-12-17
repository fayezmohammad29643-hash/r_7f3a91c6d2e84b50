# Phase 4.7.2 — Android physical-device IME validation

## Gate status

NOT RUN — physical-device evidence required. This checklist is intentionally not marked passed by CI, widget tests, or an emulator. Execute it on a real Android phone using the exact candidate APK and record the commit, device, keyboard, and evidence below.

This supplements the Phase 3 checklist at docs/testing/markdown-editor-android-ime-device-checklist.md. Run both checklists for final release approval.

## Candidate build and environment

Use the release-candidate APK built from the exact commit under review. Install it on a disposable test device and use a disposable note; never test against irreplaceable user content.

Capture environment details with:

    git rev-parse HEAD
    adb shell getprop ro.product.manufacturer
    adb shell getprop ro.product.model
    adb shell getprop ro.build.version.release
    adb shell getprop ro.build.version.sdk
    adb shell settings get secure default_input_method
    adb shell wm size
    adb shell wm density

Record the active keyboard app and version from Android Settings if it is not Gboard. Enable Arabic and English layouts. Keep suggestions/autocorrect enabled for the relevant scenarios.

## Disposable test note

Paste this exact fixture into a new note:

    # اختبار IME للعناصر التفاعلية

    فقرة عربية قبل [رابط داخلي](observant://note/page_42) وبعد English.

    | الاسم | الوصف |
    | --- | --- |
    | خلية عربية | قيمة أولى |

    > [!NOTE] تنبيه عربي
    > اكتب هنا بالعربية ثم English، وبدّل لوحة المفاتيح أثناء التأليف.

    نص عربي قبل المعادلة $x^2 + \frac{a}{b}$ وبعدها.

    $$
    \sum_{i=1}^{20} \frac{x_i^2}{1+\alpha_i}
    $$

    ~~~mermaid
    flowchart TD
      A[بداية] --> B[مرحلة ثانية]
      B --> C[نهاية]
    ~~~

    ~~~dart
    void main() {
      // اكتب تعليقًا عربيًا ثم English.
      print('مرحبا');
    }
    ~~~

## Required physical scenarios

For each scenario, verify the live view, caret/selection, composing underline, and the saved/reopened canonical Markdown source.

| ID | Scenario | Procedure | Required result |
|---|---|---|---|
| IME-01 | Arabic table cell | Expand the table editor, select the Arabic body cell, type several Arabic words and punctuation using the phone keyboard, then move to the next cell with Tab/Shift+Tab where supported. | Cell selection and source caret stay aligned; exact text is saved once; neighboring cells and delimiters remain unchanged. |
| IME-02 | Arabic callout | Open callout content editing, type Arabic continuously, switch to English and back while composing, accept a suggestion, then save. | No dropped/duplicated characters; callout quote prefixes and neighboring paragraphs remain intact. |
| IME-03 | Arabic link paragraph | Place caret immediately before/after the internal link and type Arabic/English text; move across the link with selection handles. | Link target and delimiters remain intact; bidi caret movement and selection are correct. |
| IME-04 | Inline and block math in RTL text | Type Arabic before and after inline math; open the math source editor and enter Latin TeX; commit and reopen. | Surrounding Arabic remains ordered and unchanged; TeX delimiters and content are preserved. |
| IME-05 | Code block inside Arabic document | Enter the code body through the unified editor; type Latin code, Arabic comments, punctuation and emoji; use Home/End and arrow keys. | Code fence/language remain valid; LTR code editing works without corrupting surrounding RTL paragraphs. |
| IME-06 | Mermaid inside RTL document | Open Mermaid source editor; type diagram identifiers and Arabic labels, switch keyboard layouts, then commit. | Diagram source is preserved; preview/error status does not steal focus or reset the caret. |
| IME-07 | Composition lifecycle | In table, callout, and unified editor, type a word while the keyboard shows the composing underline; accept autocorrect; continue typing without leaving the field. | Composing range is committed exactly once; cursor remains at the expected UTF-16 position; no flicker or lost character. |
| IME-08 | Mixed-direction selection | Select a phrase spanning Arabic and English, replace it, partially delete it, and move caret across the boundary. | Selection handles and caret match the intended graphemes; emoji/diacritics are not split. |
| IME-09 | Focus and keyboard lifecycle | Hide/show keyboard, switch language, leave and return to editor, then use app Undo/Redo. | Focus is restored intentionally; source, history and caret remain coherent. |
| IME-10 | Persistence | Save the note, leave the screen, reopen it, and compare the entire Markdown source byte-for-byte against the expected final text. | No lost text, duplicated composing text, altered fence, or corrupted source range. |

Repeat IME-01, IME-02, and IME-07 with the device's second supported keyboard if available.

## Evidence to attach

- Screen recording covering IME-01, IME-02, IME-07 and IME-10.
- Exact final Markdown source exported from the disposable note.
- adb logcat -d -t 3000 > phase4-ime-logcat.txt immediately after any failure.
- Screenshot of keyboard language/version and Android system information.
- Candidate APK SHA-256 and commit SHA.

Do not mark PASS based on a screenshot of a static state. Record each scenario independently and reproduce failures twice before triage.

## Result record

| Field | Value |
|---|---|
| Commit SHA | NOT RECORDED |
| APK SHA-256 | NOT RECORDED |
| Device manufacturer/model | NOT RECORDED |
| Android version/API | NOT RECORDED |
| Keyboard name/version | NOT RECORDED |
| Enabled languages | NOT RECORDED |
| Display size/density | NOT RECORDED |
| Test date | NOT RECORDED |
| Tester/evidence location | NOT RECORDED |

| Scenario | Status | Evidence / notes |
|---|---|---|
| IME-01 through IME-10 | NOT RUN | Physical device not available to this CI session. |

## Gate decision

BLOCKED / NOT APPROVED. Release approval requires all IME-01–IME-10 to pass on a physical Android device with the exact candidate APK and evidence attached. Emulator and Flutter widget tests are supplementary only.
