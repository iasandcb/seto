package com.ias.seto

import android.view.inputmethod.EditorInfo
import android.text.InputType
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SoftLayoutTest {
    private val korean = SoftLayout.State(korean = true)
    private val english = SoftLayout.State(korean = false)
    private fun letter(base: Char) = SoftLayout.Key(SoftLayout.Kind.Letter, base)
    private fun number(base: Char) = SoftLayout.Key(SoftLayout.Kind.Number, base)

    @Test fun rowsMatchTheIosTouchKeyboard() {
        assertEquals("1234567890", SoftLayout.numberRow.joinToString("") { it.base.toString() })
        assertEquals("qwertyuiop", SoftLayout.topRow.joinToString("") { it.base.toString() })
        assertEquals("asdfghjkl", SoftLayout.homeRow.joinToString("") { it.base.toString() })
        assertEquals("zxcvbnm", SoftLayout.bottomLetters.joinToString("") { it.base.toString() })
        assertEquals(
            listOf(
                SoftLayout.Kind.Globe, SoftLayout.Kind.Symbol, SoftLayout.Kind.Language,
                SoftLayout.Kind.Hyphen, SoftLayout.Kind.Space, SoftLayout.Kind.Period,
                SoftLayout.Kind.Question, SoftLayout.Kind.Return,
            ),
            SoftLayout.bottomRow.map { it.kind },
        )
        assertEquals(44, SoftLayout.KEY_HEIGHT_DP)
        assertEquals(11, SoftLayout.ROW_GAP_DP)
        assertEquals(4, SoftLayout.KEY_GAP_DP)
        assertEquals(14, SoftLayout.SHIFT_GAP_DP)
        assertEquals(0.05f, SoftLayout.HOME_INSET)
        assertEquals(32, SoftLayout.GLOBE_WIDTH_DP)
        assertEquals(5, SoftLayout.CORNER_RADIUS_DP)
    }

    @Test fun letterCapsStackDubeolAndQwertyWithTheActiveModeFirst() {
        val q = letter('q')
        val y = letter('y')
        assertEquals("ㅂ\nq", SoftLayout.face(q, korean).text)
        assertEquals("q\nㅂ", SoftLayout.face(q, english).text)
        assertEquals("ㅃ\nQ", SoftLayout.face(q, korean.copy(shifted = true)).text)
        assertEquals("Q\nㅃ", SoftLayout.face(q, english.copy(shifted = true)).text)
        assertEquals("ㅛ\nY", SoftLayout.face(y, korean.copy(shifted = true)).text)
        assertEquals("한글 ㅂ, 영문 q, 현재 ㅂ", SoftLayout.face(q, korean).label)
        assertEquals(17, SoftLayout.face(q, korean).textSizeSp)
        assertEquals(21, SoftLayout.face(q, korean.copy(symbols = true)).textSizeSp)
        assertEquals(SoftLayout.Effect.Compose('q'), SoftLayout.tap(q, korean))
        assertEquals(SoftLayout.Effect.Compose('Q'), SoftLayout.tap(q, korean.copy(shifted = true)))
        assertEquals(SoftLayout.Effect.Compose('Q'), SoftLayout.longPress(q, korean))
        assertEquals(SoftLayout.Effect.Literal("Q"), SoftLayout.longPress(q, english.copy(direct = true)))
        assertEquals("ㄱ\nr", SoftLayout.face(letter('r'), korean).text)
        assertEquals("ㅐ\no", SoftLayout.face(letter('o'), korean).text)
    }

    @Test fun numberRowShowsDigitAndShiftSymbolInBothLanguages() {
        val one = number('1')
        val four = number('4')
        val nine = number('9')
        val zero = number('0')
        val shifted = korean.copy(shifted = true)
        assertEquals("1 !", SoftLayout.face(one, korean).text)
        assertEquals("1 !", SoftLayout.face(one, english).text)
        assertEquals("9 ·", SoftLayout.face(nine, korean).text)
        assertEquals("0 ~", SoftLayout.face(zero, english).text)
        assertEquals("! 1", SoftLayout.face(one, shifted).text)
        assertEquals("· 9", SoftLayout.face(nine, shifted).text)
        assertEquals("~ 0", SoftLayout.face(zero, shifted).text)
        assertEquals("숫자 1, Shift !, 현재 !", SoftLayout.face(one, shifted).label)
        assertEquals("숫자 9, Shift ·, 현재 ·", SoftLayout.face(nine, shifted).label)
        assertEquals("숫자 0, Shift ~, 현재 ~", SoftLayout.face(zero, shifted).label)
        assertEquals("숫자 1, Shift !, 현재 1", SoftLayout.face(one, korean).label)
        assertEquals(SoftLayout.Effect.Literal("1"), SoftLayout.tap(one, korean))
        assertEquals(SoftLayout.Effect.Literal("!"), SoftLayout.tap(one, shifted))
        assertEquals(SoftLayout.Effect.Literal("·"), SoftLayout.tap(nine, shifted))
        assertEquals(SoftLayout.Effect.Literal("~"), SoftLayout.tap(zero, shifted))
        assertEquals(SoftLayout.Effect.Literal("!"), SoftLayout.longPress(one, korean))
        assertEquals(SoftLayout.Effect.Literal("·"), SoftLayout.longPress(nine, korean))
        assertEquals(SoftLayout.Effect.Literal("~"), SoftLayout.longPress(zero, english))
        assertEquals(SoftLayout.Effect.Literal("4"), SoftLayout.tap(four, english))
        assertEquals(SoftLayout.Effect.Literal("$"), SoftLayout.longPress(four, english))
        assertEquals("1 !", SoftLayout.face(one, korean.copy(symbols = true)).text)
        assertEquals("· 9", SoftLayout.face(nine, shifted.copy(symbols = true)).text)
        assertEquals(SoftLayout.Effect.Literal("!"), SoftLayout.longPress(one, korean.copy(symbols = true)))
        assertEquals(SoftLayout.Effect.Literal("·"), SoftLayout.longPress(nine, korean.copy(symbols = true)))
        assertEquals(17, SoftLayout.face(one, korean).textSizeSp)
        assertEquals("!@#$%^&*·~", SoftLayout.NUMBER_SHIFT_SYMBOLS)
        assertEquals('·', SoftLayout.numberShift('9'))
        assertEquals('~', SoftLayout.numberShift('0'))
        assertEquals('(', SoftLayout.qwertyShift('9'))
        assertEquals(')', SoftLayout.qwertyShift('0'))
    }

    @Test fun symbolLayerMatchesTheIosMapAndDoesNotCompose() {
        val expected = mapOf(
            'q' to '-', 'w' to '/', 'e' to ':', 'r' to ';', 't' to '(',
            'y' to ')', 'u' to '₩', 'i' to '&', 'o' to '@', 'p' to '~',
            'a' to ',', 's' to '+', 'd' to '!', 'f' to '\'', 'g' to '"',
            'h' to '[', 'j' to ']', 'k' to '{', 'l' to '}', ';' to '+',
            'z' to '=', 'x' to '_', 'c' to '*', 'v' to '%', 'b' to '<',
            'n' to '>', 'm' to '\\',
        )
        val symbols = korean.copy(symbols = true)
        val present = (SoftLayout.topRow + SoftLayout.homeRow + SoftLayout.bottomLetters).map { it.base }.toSet()
        expected.forEach { (base, glyph) ->
            assertEquals(glyph, SoftLayout.symbolFor(base))
            if (base !in present) return@forEach
            val key = letter(base)
            assertEquals(glyph.toString(), SoftLayout.face(key, symbols).text)
            assertEquals(SoftLayout.Effect.Literal(glyph.toString()), SoftLayout.tap(key, symbols))
            assertNull(SoftLayout.longPress(key, symbols))
        }
        assertEquals('+', SoftLayout.symbolFor(';'))
    }

    @Test fun referenceMarkHoldAndBottomKeys() {
        val mark = SoftLayout.Key(SoftLayout.Kind.Symbol)
        val language = SoftLayout.Key(SoftLayout.Kind.Language)
        val hyphen = SoftLayout.Key(SoftLayout.Kind.Hyphen)
        val space = SoftLayout.Key(SoftLayout.Kind.Space)
        val period = SoftLayout.Key(SoftLayout.Kind.Period)
        val question = SoftLayout.Key(SoftLayout.Kind.Question)
        assertEquals(SoftLayout.Effect.ToggleSymbols, SoftLayout.tap(mark, korean))
        assertEquals(SoftLayout.Effect.ConvertWord, SoftLayout.longPress(mark, korean))
        assertEquals("↔", SoftLayout.face(language, korean).text)
        assertEquals("한영 전환 및 자동 변환 되돌리기", SoftLayout.face(language, korean).label)
        assertEquals(SoftLayout.AUTO_SWITCH_MENU, "자동 한영 전환")
        assertEquals("자동 한영 켜짐", SoftLayout.autoSwitchState(true))
        assertEquals("자동 한영 꺼짐", SoftLayout.autoSwitchState(false))
        assertEquals(SoftLayout.Effect.ToggleLanguage, SoftLayout.tap(language, korean))
        assertEquals(SoftLayout.Effect.ShowAutoMenu, SoftLayout.longPress(language, korean))
        assertEquals(SoftLayout.Effect.Literal("-"), SoftLayout.tap(hyphen, korean))
        assertEquals(SoftLayout.Effect.Literal("→"), SoftLayout.longPress(hyphen, korean))
        assertEquals(SoftLayout.Effect.Compose(' '), SoftLayout.tap(space, korean))
        assertEquals(SoftLayout.Effect.Literal("\t"), SoftLayout.longPress(space, korean))
        assertEquals(SoftLayout.Effect.Literal("."), SoftLayout.tap(period, korean))
        assertEquals(SoftLayout.Effect.Literal(","), SoftLayout.longPress(period, korean))
        assertEquals(SoftLayout.Effect.Literal("?"), SoftLayout.tap(question, korean))
        assertEquals(SoftLayout.Effect.Literal("!"), SoftLayout.longPress(question, korean))
        assertEquals(22, SoftLayout.face(mark, korean).textSizeSp)
        assertEquals(18, SoftLayout.face(SoftLayout.Key(SoftLayout.Kind.Shift), korean).textSizeSp)
        assertEquals(16, SoftLayout.face(space, korean).textSizeSp)
        assertTrue(SoftLayout.face(mark, korean.copy(symbols = true)).latched)
        assertTrue(SoftLayout.face(SoftLayout.Key(SoftLayout.Kind.Shift), korean.copy(shifted = true)).latched)
    }

    @Test fun shiftClearsAfterACharacterAndNotAfterTheSymbolLayer() {
        val shifted = SoftLayout.reduce(korean, SoftLayout.Effect.Shift)
        assertTrue(shifted.shifted)
        assertFalse(SoftLayout.reduce(shifted, SoftLayout.Effect.Compose('q')).shifted)
        assertFalse(SoftLayout.reduce(shifted, SoftLayout.Effect.Literal("1")).shifted)
        val symbols = SoftLayout.reduce(shifted, SoftLayout.Effect.ToggleSymbols)
        assertTrue(symbols.shifted)
        assertTrue(symbols.symbols)
    }

    @Test fun directFieldsTypeTheVisibleLatinCharacter() {
        val direct = korean.copy(direct = true)
        assertEquals("q\nㅂ", SoftLayout.face(letter('q'), direct).text)
        assertEquals(SoftLayout.Effect.Literal("q"), SoftLayout.tap(letter('q'), direct))
        assertEquals(SoftLayout.Effect.Literal("1"), SoftLayout.tap(number('1'), direct))
        assertEquals("1 !", SoftLayout.face(number('1'), direct).text)
    }

    @Test fun dubeolCapsMatchTheIosTouchKeyboard() {
        assertEquals("ㅂㅈㄷㄱㅅㅛㅕㅑㅐㅔ", "qwertyuiop".map { SoftLayout.koreanLabel(it) }.joinToString(""))
        assertEquals("ㅁㄴㅇㄹㅎㅗㅓㅏㅣ", "asdfghjkl".map { SoftLayout.koreanLabel(it) }.joinToString(""))
        assertEquals("ㅋㅌㅊㅍㅠㅜㅡ", "zxcvbnm".map { SoftLayout.koreanLabel(it) }.joinToString(""))
        assertEquals("ㅃ", SoftLayout.koreanLabel('Q'))
        assertEquals("ㅉ", SoftLayout.koreanLabel('W'))
        assertEquals("ㄸ", SoftLayout.koreanLabel('E'))
        assertEquals("ㄲ", SoftLayout.koreanLabel('R'))
        assertEquals("ㅆ", SoftLayout.koreanLabel('T'))
        assertEquals("ㅒ", SoftLayout.koreanLabel('O'))
        assertEquals("ㅖ", SoftLayout.koreanLabel('P'))
        assertEquals("ㅛ", SoftLayout.koreanLabel('Y'))
        val q = SoftLayout.dubeolAtom('q')!!
        assertEquals('q', q.english)
        assertEquals(0x1107, q.scalar)
        assertFalse(q.jungseong)
        val shifted = SoftLayout.dubeolAtom('Q')!!
        assertEquals(0x1108, shifted.scalar)
        assertFalse(shifted.jungseong)
        val vowel = SoftLayout.dubeolAtom('O')!!
        assertEquals(0x1164, vowel.scalar)
        assertTrue(vowel.jungseong)
        assertNull(SoftLayout.dubeolAtom(' '))
        assertNull(SoftLayout.dubeolAtom('1'))
        assertEquals("1", SoftLayout.koreanLabel('1'))
    }

    @Test fun qwertyShiftMatchesHardwarePairs() {
        assertEquals(')', SoftLayout.qwertyShift('0'))
        assertEquals('!', SoftLayout.qwertyShift('1'))
        assertEquals('@', SoftLayout.qwertyShift('2'))
        assertEquals('(', SoftLayout.qwertyShift('9'))
        assertEquals('A', SoftLayout.qwertyShift('a'))
        assertEquals(':', SoftLayout.qwertyShift(';'))
        assertEquals('"', SoftLayout.qwertyShift('\''))
        assertEquals('<', SoftLayout.qwertyShift(','))
        assertEquals('>', SoftLayout.qwertyShift('.'))
        assertEquals('?', SoftLayout.qwertyShift('/'))
        assertEquals('~', SoftLayout.qwertyShift('`'))
    }
}

class BackspaceRepeatTest {
    @Test fun cadenceMatchesTheSystemKeyboard() {
        val repeat = BackspaceRepeat()
        repeat.begin(0.0)
        assertEquals(0.5, repeat.nextDeadline()!!, 0.0001)
        assertTrue(repeat.dueActions(0.49).isEmpty())
        assertEquals(listOf(BackspaceRepeat.Action.Character), repeat.dueActions(0.5))
        val allCharacters = repeat.dueActions(0.5 + 19 * 0.1)
        assertEquals(19, allCharacters.size)
        assertTrue(allCharacters.all { it == BackspaceRepeat.Action.Character })
        val firstWord = repeat.dueActions(2.5)
        assertEquals(listOf(BackspaceRepeat.Action.Word), firstWord)
        val later = repeat.dueActions(2.5 + 0.35)
        assertEquals(listOf(BackspaceRepeat.Action.Word), later)
        repeat.end()
        assertNull(repeat.nextDeadline())
        assertTrue(repeat.dueActions(10.0).isEmpty())
    }
}

class WordDeletionTest {
    @Test fun twoWordsAndAHyphenBoundary() {
        // A trailing space stays with the word before it, so the wave is "b c".
        assertEquals(listOf("c", "b "), WordDeletion.units("a b c", 2))
        assertEquals("b c", WordDeletion.units("a b c", 2).asReversed().joinToString(""))
        assertEquals(listOf("known", "well-"), WordDeletion.units("well-known", 2))
        assertEquals("well-known", WordDeletion.units("well-known", 2).asReversed().joinToString(""))
        assertEquals(listOf("hi "), WordDeletion.units("hi ", 2))
    }

    @Test fun openSyllableAndSelectionStaySingle() {
        assertTrue(WordDeletion.plan("안녕", "안녕", composing = true, selection = false).single)
        assertTrue(WordDeletion.plan("안녕", "안녕", composing = false, selection = true).single)
        assertTrue(WordDeletion.plan(null, "", composing = false, selection = false).single)
    }

    @Test fun sessionOwnedSuffixIsBackspacedBeforeTheHostRemainder() {
        val plan = WordDeletion.plan("hello world", "world", composing = false, selection = false)
        assertFalse(plan.single)
        assertEquals("hello world", plan.suffix)
        assertEquals(5, plan.sessionBackspaces)
        assertEquals("hello ", WordDeletion.hostRemainder(plan.suffix, 5, "world", "", ""))
        assertNull(WordDeletion.hostRemainder(plan.suffix, 5, "world", "wor", ""))
        assertNull(WordDeletion.hostRemainder("hello", 0, "", "", "가"))
    }

    @Test fun textOutsideTheSessionIsDeletedFromTheHost() {
        val plan = WordDeletion.plan("hello", "", composing = false, selection = false)
        assertEquals(0, plan.sessionBackspaces)
        assertEquals("hello", WordDeletion.hostRemainder(plan.suffix, 0, "", "", ""))
    }
}

class TextFitTest {
    @Test fun shrinksUntilEveryLineFitsAndNeverGrowsPastTheMax() {
        fun width(size: Float, line: String) = size * line.length
        fun height(size: Float) = size
        val fitted = fittedTextSizePx(listOf("한글", "qw"), 20f, 40f, 18f, 8f, ::width, ::height)
        assertEquals(10f, fitted, 0.01f)
        val already = fittedTextSizePx(listOf("a"), 100f, 100f, 18f, 8f, ::width, ::height)
        assertEquals(18f, already, 0.01f)
        val tiny = fittedTextSizePx(listOf("너무김"), 1f, 1f, 18f, 8f, ::width, ::height)
        assertEquals(8f, tiny, 0.01f)
    }
}

class KeyboardPolicyTest {
    @Test fun hardwareKeyboardHidesTheSoftKeyboardUntilItIsClosed() {
        assertTrue(showSoftKeyboard(KEYBOARD_NOKEYS, HARDKEYBOARDHIDDEN_NO))
        assertFalse(showSoftKeyboard(KEYBOARD_QWERTY, HARDKEYBOARDHIDDEN_NO))
        assertTrue(showSoftKeyboard(KEYBOARD_QWERTY, HARDKEYBOARDHIDDEN_YES))
    }

    @Test fun modeToastIsASingleGlyph() {
        assertEquals("한", modeToast(true))
        assertEquals("A", modeToast(false))
    }

    @Test fun returnLabelFollowsTheEditorAction() {
        val search = EditorInfo()
        search.imeOptions = EditorInfo.IME_ACTION_SEARCH
        search.inputType = InputType.TYPE_CLASS_TEXT
        assertEquals("검색", returnLabel(search))
        val multiline = EditorInfo()
        multiline.imeOptions = EditorInfo.IME_ACTION_SEARCH
        multiline.inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
        assertEquals("↵", returnLabel(multiline))
    }

    @Test fun onlyMaskedPasswordsForceEnglish() {
        val ascii = EditorInfo.IME_FLAG_FORCE_ASCII
        val quiet = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
        fun text(variation: Int, flags: Int = 0) = InputType.TYPE_CLASS_TEXT or variation or flags
        val ordinary = listOf(
            InputType.TYPE_NULL,
            text(0),
            text(0, InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS),
            text(InputType.TYPE_TEXT_VARIATION_URI),
            text(InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS),
            text(InputType.TYPE_TEXT_VARIATION_WEB_EDIT_TEXT),
            text(InputType.TYPE_TEXT_VARIATION_FILTER),
            text(InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD),
            text(InputType.TYPE_TEXT_VARIATION_PHONETIC),
        )
        for (inputType in ordinary) {
            assertFalse(Integer.toHexString(inputType), englishOnlyField(inputType, ascii))
            assertFalse(englishOnlyField(inputType, quiet))
            assertFalse(englishOnlyField(inputType, 0))
        }
        assertTrue(englishOnlyField(text(InputType.TYPE_TEXT_VARIATION_PASSWORD), ascii))
        assertTrue(englishOnlyField(text(InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD), 0))
        assertTrue(englishOnlyField(
            InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_VARIATION_PASSWORD, ascii,
        ))
    }

    @Test fun everyStartReclassifiesCommitOnlyAndAMissingSessionReopens() {
        val text = InputType.TYPE_CLASS_TEXT
        assertFalse(nextCommitOnly(englishOnly = false, inputType = text))
        assertFalse(nextCommitOnly(englishOnly = false, inputType = 0x2c001))
        assertTrue(nextCommitOnly(englishOnly = false, inputType = InputType.TYPE_NULL))
        assertFalse(nextCommitOnly(englishOnly = true, inputType = InputType.TYPE_NULL))

        assertFalse(shouldReopenSession(inputActive = false, directInput = false, hasSession = false, hasConnection = true))
        assertFalse(shouldReopenSession(inputActive = true, directInput = true, hasSession = false, hasConnection = true))
        assertFalse(shouldReopenSession(inputActive = true, directInput = false, hasSession = false, hasConnection = false))
        assertTrue(shouldReopenSession(inputActive = true, directInput = false, hasSession = false, hasConnection = true))
        assertFalse(shouldReopenSession(inputActive = true, directInput = false, hasSession = true, hasConnection = true))
    }

    @Test fun nullFieldsCommitWithoutDroppingKorean() {
        assertTrue(commitFallbackField(InputType.TYPE_NULL))
        assertTrue(commitFallbackField(0))
        assertFalse(englishOnlyField(InputType.TYPE_NULL, EditorInfo.IME_FLAG_FORCE_ASCII))
        assertFalse(commitFallbackField(InputType.TYPE_CLASS_TEXT))
        assertFalse(commitFallbackField(
            InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS,
        ))
        assertFalse(commitFallbackField(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD))
    }
}
