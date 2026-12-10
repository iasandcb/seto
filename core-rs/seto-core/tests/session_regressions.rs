mod common;

use seto_core::{KeyOutput, KeyboardLayout, Language, Lexicon, Session, SessionOptions};
use std::sync::Arc;

/// English-mode `0` is choseong ㅋ on 390. A code-like token must keep every
/// digit, including the intermediate `zou20`, while `kvaj5` still becomes 공유.
#[test]
fn alphanumeric_token_keeps_every_digit() {
    for lexicon in [
        Lexicon::load(&common::resources()).unwrap(),
        Lexicon::load_for_keyboard_files(
            &common::keyboard_resources().join("keyboard-english.txt"),
            &common::keyboard_resources().join("keyboard-korean-valid.txt"),
            &common::resources().join("korean-words.txt"),
        )
        .unwrap(),
    ] {
        let lexicon = Arc::new(lexicon);
        let mut session = Session::new(lexicon.clone());
        session.force_mode(Language::English);
        let mut typed = String::new();
        for key in "zou2026".chars() {
            typed.push(key);
            let update = session.input_char(key);
            assert_eq!(session.document(), typed, "{}", session.debug_line());
            assert_eq!(update.preedit, "", "{typed}");
            assert_eq!(session.mode(), Language::English, "{typed}");
        }

        for token in ["v20", "html50", "utf80", "i18n0", "a11y0", "AI0", "ML0", "0", "102", "2020", "zou2", "zou202"] {
            let mut session = Session::new(lexicon.clone());
            session.force_mode(Language::English);
            let mut typed = String::new();
            for key in token.chars() {
                typed.push(key);
                let update = session.input_char(key);
                assert_eq!(session.document(), typed, "{} {}", token, session.debug_line());
                assert!(
                    update.preedit.chars().all(|character| character.is_ascii_alphanumeric()),
                    "{token} {typed} preedit {}",
                    update.preedit
                );
                assert_eq!(session.mode(), Language::English, "{token}");
            }
        }

        let mut gongyu = Session::new(lexicon.clone());
        gongyu.force_mode(Language::English);
        for key in "kvaj5".chars() {
            gongyu.input_char(key);
        }
        assert_eq!(gongyu.document(), "공유", "{}", gongyu.debug_line());
        assert_eq!(gongyu.mode(), Language::Korean);

        let mut particle = Session::new(lexicon.clone());
        particle.force_mode(Language::English);
        for key in "AIhgs".chars() {
            particle.input_char(key);
        }
        assert_eq!(particle.document(), "AI는", "{}", particle.debug_line());

        let mut chat = Session::new(lexicon);
        chat.force_mode(Language::English);
        chat.input_char('j');
        chat.input_char('0');
        assert_eq!(chat.document(), "ㅇㅋ", "{}", chat.debug_line());
    }
}

#[test]
fn jj_chat_reaction_from_english_mode() {
    for lexicon in [
        Lexicon::load(&common::resources()).unwrap(),
        Lexicon::load_for_keyboard_files(
            &common::keyboard_resources().join("keyboard-english.txt"),
            &common::keyboard_resources().join("keyboard-korean-valid.txt"),
            &common::resources().join("korean-words.txt"),
        )
        .unwrap(),
    ] {
        assert!(lexicon.is_english_prefix("jj"));
        let lexicon = Arc::new(lexicon);
        for (keys, expected) in
            [("jj", "ㅇㅇ"), ("jj ", "ㅇㅇ "), ("jj.", "jj."), ("jj\n", "ㅇㅇ\n"), ("jjs ", "jjs "), ("JJ ", "JJ ")]
        {
            let mut session = Session::new(lexicon.clone());
            session.force_mode(Language::English);
            for key in keys.chars() {
                session.input_char(key);
            }
            assert_eq!(session.document(), expected, "{keys}");
        }
    }
}

#[test]
fn merge_stays_korean_at_word_boundary() {
    // Same 390 keys as Swift's mergeStaysKoreanAtWordBoundary; also exercise
    // the trimmed validity list shipped on Android.
    for lexicon in [
        Lexicon::load(&common::resources()).unwrap(),
        Lexicon::load_for_keyboard_files(
            &common::keyboard_resources().join("keyboard-english.txt"),
            &common::keyboard_resources().join("keyboard-korean-valid.txt"),
            &common::resources().join("korean-words.txt"),
        )
        .unwrap(),
    ] {
        let lexicon = Arc::new(lexicon);
        for (keys, expected) in [("itld", "머지"), ("itldmfkv", "머지하고")] {
            let mut session = Session::new(lexicon.clone());
            for key in keys.chars() {
                session.input_char(key);
            }
            assert_eq!(session.document(), expected);
            session.input_char(' ');
            assert_eq!(session.document(), format!("{expected} "));
        }
    }
}

fn type_on(lexicon: &Arc<Lexicon>, layout: KeyboardLayout, mode: Language, keys: &str) -> (String, Language) {
    let mut session =
        Session::with_options(Arc::clone(lexicon), SessionOptions { layout, mode, ..SessionOptions::default() });
    for key in keys.chars() {
        session.input_char(key);
    }
    (session.document(), session.mode())
}

/// `sody` is a Webster headword only as a US dialect of soda. On 두벌식 those
/// keys are 내요, so the Hangul reading wins. 해요/돼요/가요 follow the same
/// rule. Real English words whose two-set reading also ends in 요 stay English.
#[test]
fn sody_and_common_yo_forms_beat_obscure_english() {
    let listed = Arc::new(Lexicon::new(
        &[
            "sody", "gody", "ehody", "rkdy", "ehldy", "hello", "giddy", "world", "wordy", "shady", "toddy", "ready",
            "body", "study", "rhapsody", "soda", "andy", "rudy",
        ],
        &["내", "해", "가", "돼", "되", "나"],
    ));
    for mode in [Language::Korean, Language::English] {
        for (keys, expected) in [
            ("sody", "내요"),
            ("sody ", "내요 "),
            ("sody.", "내요."),
            ("gody ", "해요 "),
            ("ehody ", "돼요 "),
            ("rkdy ", "가요 "),
            ("ehldy ", "되요 "),
            ("skdy ", "나요 "),
            ("hello sody ", "hello 내요 "),
        ] {
            let (document, _) = type_on(&listed, KeyboardLayout::Dubeol, mode, keys);
            assert_eq!(document, expected, "listed lexicon {mode:?} {keys}");
        }
        for word in
            ["giddy", "world", "wordy", "shady", "toddy", "ready", "body", "study", "rhapsody", "soda", "andy", "rudy"]
        {
            let keys = format!("{word} ");
            let (document, mode_after) = type_on(&listed, KeyboardLayout::Dubeol, mode, &keys);
            assert_eq!(document, keys, "listed lexicon {mode:?} {word}");
            assert_eq!(mode_after, Language::English, "listed lexicon {mode:?} {word}");
        }
    }

    let bundled = [
        Arc::new(Lexicon::load(&common::resources()).unwrap()),
        Arc::new(
            Lexicon::load_for_keyboard_files(
                &common::keyboard_resources().join("keyboard-english.txt"),
                &common::keyboard_resources().join("keyboard-korean-valid.txt"),
                &common::resources().join("korean-words.txt"),
            )
            .unwrap(),
        ),
    ];
    for lexicon in &bundled {
        assert!(!lexicon.is_english_word("sody"));
        assert!(!lexicon.is_english_word("sodies"));
        assert!(!lexicon.is_english_prefix("sody"));
        for mode in [Language::Korean, Language::English] {
            for (keys, expected) in [
                ("sody", "내요"),
                ("sody ", "내요 "),
                ("gody ", "해요 "),
                ("ehody ", "돼요 "),
                ("rkdy ", "가요 "),
                ("ehldy ", "되요 "),
                ("skdy ", "나요 "),
                ("hello sody ", "hello 내요 "),
            ] {
                let (document, mode_after) = type_on(lexicon, KeyboardLayout::Dubeol, mode, keys);
                assert_eq!(document, expected, "{mode:?} {keys}");
                if keys.ends_with(' ') {
                    assert_eq!(mode_after, Language::Korean, "{mode:?} {keys}");
                }
            }
            for word in ["world", "giddy", "shady", "wordy", "ready", "body", "study", "rhapsody", "soda"] {
                let keys = format!("{word} ");
                let (document, mode_after) = type_on(lexicon, KeyboardLayout::Dubeol, mode, &keys);
                assert_eq!(document, keys, "{mode:?} {word}");
                assert_eq!(mode_after, Language::English, "{mode:?} {word}");
            }
            for layout in [KeyboardLayout::Sebeol390, KeyboardLayout::SebeolFinal] {
                let (document, mode_after) = type_on(lexicon, layout, mode, "hrj4 ");
                assert_eq!(document, "내요 ", "{layout:?} {mode:?}");
                assert_eq!(mode_after, Language::Korean, "{layout:?} {mode:?}");
            }
        }
    }
}

/// `e2e` is end-to-end. On 390 the keys are bare jamo ㅕㅆㅕ (ㅕ, ㅆ, ㅕ), not a
/// syllable, so Hangul mode used to keep that reading. The same letter-2-letter
/// shape (`b2b`, `p2p`, `b2c`) is an alphanumeric token. A vowel-row digit can
/// still be a real syllable (`k8s`), and `kvaj5` is still 공유.
#[test]
fn e2e_in_hangul_mode() {
    let lexicons = [
        Arc::new(Lexicon::load(&common::resources()).unwrap()),
        Arc::new(
            Lexicon::load_for_keyboard_files(
                &common::keyboard_resources().join("keyboard-english.txt"),
                &common::keyboard_resources().join("keyboard-korean-valid.txt"),
                &common::resources().join("korean-words.txt"),
            )
            .unwrap(),
        ),
    ];
    for lexicon in &lexicons {
        for token in ["e2e", "b2b", "p2p", "b2c", "c2c"] {
            assert!(lexicon.is_code_token(token), "{token}");
        }
        assert!(!lexicon.is_code_token("k8s"));
        assert!(!lexicon.is_code_token("v2a"));
        for layout in [KeyboardLayout::Sebeol390, KeyboardLayout::SebeolFinal, KeyboardLayout::Dubeol] {
            for mode in [Language::Korean, Language::English] {
                for token in ["e2e", "b2b", "p2p", "b2c"] {
                    let (document, _) = type_on(lexicon, layout, mode, token);
                    assert_eq!(document, token, "{layout:?} {mode:?} {token}");
                    let keys = format!("{token} ");
                    let (document, mode_after) = type_on(lexicon, layout, mode, &keys);
                    assert_eq!(document, keys, "{layout:?} {mode:?} {token}");
                    assert_eq!(mode_after, Language::English, "{layout:?} {mode:?} {token}");
                }
            }
            // `2` is also ㅆ on 390/최종. `r2h` is the vowel and batchim of 했
            // plus the next choseong, so that slice must not turn deploy했ㄴ
            // into Latin. Two-set input spells 했 with different keys.
            if layout != KeyboardLayout::Dubeol {
                let (document, mode_after) = type_on(lexicon, layout, Language::Korean, "deploymr2h");
                assert_eq!(document, "deploy했ㄴ", "{layout:?} {mode_after:?}");
                let (document, _) = type_on(lexicon, layout, Language::Korean, "deploymr2hgsuc");
                assert_eq!(document, "deploy했는데", "{layout:?}");
            }
        }
    }
}

/// `an` is the syllable 무 on 두벌식, and `le` is 져 on 390. Without this,
/// scoring keeps that syllable and spells the rest with short English hits
/// (무sible, ansib져). The same split hits other unlisted tech words.
#[test]
fn ansible_stays_english() {
    let lexicons = [
        Arc::new(Lexicon::load(&common::resources()).unwrap()),
        Arc::new(
            Lexicon::load_for_keyboard_files(
                &common::keyboard_resources().join("keyboard-english.txt"),
                &common::keyboard_resources().join("keyboard-korean-valid.txt"),
                &common::resources().join("korean-words.txt"),
            )
            .unwrap(),
        ),
    ];
    for lexicon in &lexicons {
        assert!(lexicon.is_english_word("ansible"));
        assert!(lexicon.is_english_prefix("ansi"));
        assert!(!lexicon.is_english_word("splunk"));
        for layout in [KeyboardLayout::Dubeol, KeyboardLayout::Sebeol390, KeyboardLayout::SebeolFinal] {
            for mode in [Language::Korean, Language::English] {
                for suffix in ["", " "] {
                    let keys = format!("ansible{suffix}");
                    let (document, mode_after) = type_on(lexicon, layout, mode, &keys);
                    assert_eq!(document, keys, "{layout:?} {mode:?}");
                    if suffix == " " {
                        assert_eq!(mode_after, Language::English, "{layout:?} {mode:?}");
                    }
                }
                // Leading syllable 네, then Latin `lunk`. Not a dictionary word, so
                // this is the same split as ansible rather than the word list.
                // 390 `splunk` is only bare jamo and stays Korean.
                if layout == KeyboardLayout::Dubeol {
                    let (document, _) = type_on(lexicon, layout, mode, "splunk ");
                    assert_eq!(document, "splunk ", "{mode:?}");
                }
            }
        }
    }
}

/// `lean` is 졍ㅅ on 390. The syllable is still open, so the buffer stays
/// Hangul through the last letter (`health` must not leave Hangul at `heal`).
/// A word boundary replaces that unfinished choseong with the English word.
/// The same shape covers leak/leap, neal, heal, helen, and llvm.
#[test]
fn lean_and_similar_trailing_choseong_words_switch_to_english() {
    let lexicons = [
        Arc::new(Lexicon::load(&common::resources()).unwrap()),
        Arc::new(
            Lexicon::load_for_keyboard_files(
                &common::keyboard_resources().join("keyboard-english.txt"),
                &common::keyboard_resources().join("keyboard-korean-valid.txt"),
                &common::resources().join("korean-words.txt"),
            )
            .unwrap(),
        ),
    ];
    for lexicon in &lexicons {
        for word in ["lean", "leak", "leap", "neal", "heal", "helen", "llvm"] {
            assert!(lexicon.is_english_word(word), "{word}");
        }
        for layout in [KeyboardLayout::Sebeol390, KeyboardLayout::SebeolFinal] {
            // These stay a trailing choseong through the last letter.
            for word in ["lean", "leak", "leap", "neal", "heal", "helen", "llvm", "health"] {
                let open = step_documents(lexicon, layout, word);
                assert!(
                    open.last().is_some_and(|text| text != word),
                    "{layout:?} {word} flipped before a boundary: {open:?}"
                );
                let (committed, _) = type_on(lexicon, layout, Language::Korean, &format!("{word} "));
                assert_eq!(committed, format!("{word} "), "{layout:?}");
            }
            // Longer words failed the Swift sweep at the shorter English word.
            for (word, at, hangul) in [
                ("leaning", 4, "졍ㅅ"),
                ("leaky", 4, "졍ㄱ"),
                ("leaks", 4, "졍ㄱ"),
                ("healer", 4, "녕ㅈ"),
                ("health", 4, "녕ㅈ"),
                ("height", 5, "녀므ㄴ"),
            ] {
                let open = step_documents(lexicon, layout, word);
                assert_eq!(open.get(at - 1).map(String::as_str), Some(hangul), "{layout:?} {word}");
            }

            let lean_steps = step_documents(lexicon, layout, "lean");
            assert_eq!(lean_steps, ["ㅈ", "져", "졍", "졍ㅅ"], "{layout:?}");

            // 녀ㅉ is still one choseong. The next letter is what makes hello.
            let hello_steps = step_documents(lexicon, layout, "hello");
            assert_eq!(hello_steps, ["ㄴ", "녀", "녀ㅈ", "녀ㅉ", "hello"], "{layout:?}");
            let (hell, mode_after) = type_on(lexicon, layout, Language::Korean, "hell ");
            assert_eq!(hell, "hell ", "{layout:?}");
            // The conversion happens at the boundary, after the doubled choseong
            // had already kept the buffer in Korean, so the mode stays Korean.
            assert_eq!(mode_after, Language::Korean, "{layout:?}");

            // 형식 is meandx. `mean` must not become English in the middle.
            let mean_steps = step_documents(lexicon, layout, "meandx");
            assert_eq!(mean_steps.last().map(String::as_str), Some("형식"), "{layout:?} {mean_steps:?}");
            assert_eq!(mean_steps.get(3).map(String::as_str), Some("형ㅅ"), "{layout:?}");
            let (mean, _) = type_on(lexicon, layout, Language::Korean, "mean ");
            assert_eq!(mean, "mean ", "{layout:?}");

            let ivy_steps = step_documents(lexicon, layout, "ivyguf");
            assert_eq!(ivy_steps.get(2).map(String::as_str), Some("모ㄹ"), "{layout:?}");
            assert_eq!(ivy_steps.last().map(String::as_str), Some("모르다"), "{layout:?}");
            let (ivy, mode_after) = type_on(lexicon, layout, Language::Korean, "ivy ");
            assert_eq!(ivy, "모ㄹ ", "{layout:?}");
            assert_eq!(mode_after, Language::Korean, "{layout:?}");

            let (input, _) = type_on(lexicon, layout, Language::Korean, "jd3yex ");
            assert_eq!(input, "입력 ", "{layout:?}");
        }
    }
}

/// `wsl` is ㄹㄴㅈ on 390: jongseong, jongseong, choseong, with no vowel.
/// That is not a Korean syllable. English mode already kept the QWERTY
/// letters (only chat reactions such as `jj` and `mm` → ㅎㅎ leave English).
/// Korean mode was keeping the consonant run because the word was missing
/// from the dictionary, so `ws` — now a prefix — flipped the leading `w`
/// back to ㄹㄴ. The same shape covers other consonant-only tech words.
#[test]
fn consonant_tech_words_stay_english() {
    let words = ["wsl", "jsx", "qml", "pwsh", "ssl"];
    let lexicons = [
        Arc::new(Lexicon::load(&common::resources()).unwrap()),
        Arc::new(
            Lexicon::load_for_keyboard_files(
                &common::keyboard_resources().join("keyboard-english.txt"),
                &common::keyboard_resources().join("keyboard-korean-valid.txt"),
                &common::resources().join("korean-words.txt"),
            )
            .unwrap(),
        ),
    ];
    for lexicon in &lexicons {
        for word in words {
            assert!(lexicon.is_english_word(word), "{word}");
            assert!(lexicon.is_english_prefix(&word[..word.len() - 1]), "{word} prefix");
        }
        for layout in [KeyboardLayout::Sebeol390, KeyboardLayout::SebeolFinal] {
            for mode in [Language::Korean, Language::English] {
                for word in words {
                    let open = step_documents(lexicon, layout, word);
                    assert_eq!(open.last().map(String::as_str), Some(word), "{layout:?} {mode:?} {open:?}");
                    assert!(
                        !mid_word_latin_flipped(lexicon, layout, mode, word),
                        "{layout:?} {mode:?} {word} flipped mid-word: {open:?}"
                    );
                    let (committed, mode_after) = type_on(lexicon, layout, mode, &format!("{word} "));
                    assert_eq!(committed, format!("{word} "), "{layout:?} {mode:?}");
                    assert_eq!(mode_after, Language::English, "{layout:?} {mode:?} {word}");
                }
                // English mode must not adopt ㄹㄴㅈ even before the word is known.
                let mut session = Session::with_options(
                    Arc::clone(lexicon),
                    SessionOptions { layout, mode: Language::English, ..SessionOptions::default() },
                );
                for key in "wsl".chars() {
                    session.input_char(key);
                    assert_eq!(session.mode(), Language::English, "{layout:?}");
                }
                assert_eq!(session.document(), "wsl", "{layout:?}");
            }
            // Korean mode shows each letter of `wsl` as Latin, including the
            // prefix `ws`, instead of rewriting it to ㄹㄴㅈ.
            let steps = step_documents(lexicon, layout, "wsl");
            assert_eq!(steps, ["w", "ws", "wsl"], "{layout:?}");
            let (bare, mode_after) = type_on(lexicon, layout, Language::Korean, "wsl");
            assert_eq!(bare, "wsl", "{layout:?}");
            assert_eq!(mode_after, Language::English, "{layout:?}");
        }
    }

    // The rule is the dictionary, not a special case for these letters.
    let custom = Arc::new(Lexicon::new(&["qzp"], &["한글"]));
    for mode in [Language::Korean, Language::English] {
        let (known, mode_after) = type_on(&custom, KeyboardLayout::Sebeol390, mode, "qzp ");
        assert_eq!(known, "qzp ", "{mode:?}");
        assert_eq!(mode_after, Language::English, "{mode:?}");
    }
    let (unknown, mode_after) = type_on(&custom, KeyboardLayout::Sebeol390, Language::Korean, "qzq ");
    assert_ne!(unknown, "qzq ", "{unknown}");
    assert_eq!(mode_after, Language::Korean);
    let (english_unknown, mode_after) = type_on(&custom, KeyboardLayout::Sebeol390, Language::English, "qzq ");
    assert_eq!(english_unknown, "qzq ");
    assert_eq!(mode_after, Language::English);

    // Chat reactions still leave English. `jj` is ㅇㅇ, `mm` is ㅎㅎ.
    let desktop = Arc::new(Lexicon::load(&common::resources()).unwrap());
    let (jj, _) = type_on(&desktop, KeyboardLayout::Sebeol390, Language::English, "jj");
    assert_eq!(jj, "ㅇㅇ");
    let (mm, _) = type_on(&desktop, KeyboardLayout::Sebeol390, Language::English, "mm");
    assert_eq!(mm, "ㅎㅎ");
}

/// Mirrors `commonEnglishWordsDoNotFlipMidWord`: once a prefix is on screen as
/// Latin, a still-plausible English continuation must not turn back into Hangul.
fn mid_word_latin_flipped(lexicon: &Arc<Lexicon>, layout: KeyboardLayout, mode: Language, word: &str) -> bool {
    let mut session =
        Session::with_options(Arc::clone(lexicon), SessionOptions { layout, mode, ..SessionOptions::default() });
    let mut typed = String::new();
    let mut latin = false;
    for character in word.chars() {
        typed.push(character);
        session.input_char(character);
        if session.document() == typed {
            latin = true;
            continue;
        }
        let lower = typed.to_lowercase();
        if latin && (lexicon.is_english_word(&lower) || lexicon.is_english_prefix(&lower)) {
            return true;
        }
    }
    false
}

/// `m m .` is ㅎㅎ. on 세벌식 390. A period after two or more bare jamo was
/// kept in the buffer so a domain label like `namu.` could be recovered, and
/// `label_stays_english` then treated every label with fewer than two
/// syllables as Latin. ㅎㅎ has no syllable, so the buffer became `mm.` and
/// the mode switched to English. The same shape is ㅋㅋ, ㅠㅠ, ㅜㅜ, ㄱㄱ,
/// ㅇㅇ, ㄴㄴ, ㅡㅡ, and the short marks ㄱㅅ·ㅎㅇ. A real English word
/// (`ss`, `aa`, `wsl`) and a mixed label (`namu`, `www`) still take the period.
#[test]
fn chat_jamo_keeps_trailing_punctuation() {
    let lexicons = [
        Arc::new(Lexicon::load(&common::resources()).unwrap()),
        Arc::new(
            Lexicon::load_for_keyboard_files(
                &common::keyboard_resources().join("keyboard-english.txt"),
                &common::keyboard_resources().join("keyboard-korean-valid.txt"),
                &common::resources().join("korean-words.txt"),
            )
            .unwrap(),
        ),
    ];
    let sebeol = [
        ("mm.", "ㅎㅎ."),
        ("mmm.", "ㅎㅎㅎ."),
        ("mm,", "ㅎㅎ,"),
        ("mm ", "ㅎㅎ "),
        ("mm\n", "ㅎㅎ\n"),
        ("00.", "ㅋㅋ."),
        ("000.", "ㅋㅋㅋ."),
        ("55.", "ㅠㅠ."),
        ("99.", "ㅜㅜ."),
        ("bb.", "ㅜㅜ."),
        ("jj.", "ㅇㅇ."),
        ("hh.", "ㄴㄴ."),
        ("gg.", "ㅡㅡ."),
        ("kn.", "ㄱㅅ."),
        ("mj.", "ㅎㅇ."),
        ("j0.", "ㅇㅋ."),
        ("j00.", "ㅇㅋㅋ."),
        ("kk.", "ㄲ."),
    ];
    let english = [
        ("m.", "m."),
        ("namu.", "namu."),
        ("namu.wiki", "namu.wiki"),
        ("wsl.", "wsl."),
        ("agents.md", "agents.md"),
        ("ss.", "ss."),
        ("aa.", "aa."),
        // `xx` is an English prefix, and a lone jongseong is already Latin,
        // so ㄱㄱ is not on screen for the period to preserve.
        ("xx.", "xx."),
        ("www.", "www."),
        ("www.example", "www.example"),
        ("to.", "to."),
        ("pp.", "pp."),
        ("hello.", "hello."),
        ("a.b.c", "a.b.c"),
    ];
    for lexicon in &lexicons {
        for layout in [KeyboardLayout::Sebeol390, KeyboardLayout::SebeolFinal] {
            for (keys, expected) in sebeol {
                let (document, mode_after) = type_on(lexicon, layout, Language::Korean, keys);
                assert_eq!(document, expected, "{layout:?} {keys}");
                assert_eq!(mode_after, Language::Korean, "{layout:?} {keys}");
            }
            // The period ends the word and leaves the mode in Korean, so the
            // next syllable is still Hangul. On 390, `?` is the same glyph in
            // both readings. On 최종 the `?` key inserts `!`, and `B` inserts `?`.
            let (followed, mode_after) = type_on(lexicon, layout, Language::Korean, "mm.kf");
            assert_eq!(followed, "ㅎㅎ.가", "{layout:?}");
            assert_eq!(mode_after, Language::Korean, "{layout:?}");
            let (question_key, mode_after) = type_on(lexicon, layout, Language::Korean, "mm?");
            let question = if layout == KeyboardLayout::SebeolFinal { "ㅎㅎ!" } else { "ㅎㅎ?" };
            assert_eq!(question_key, question, "{layout:?}");
            assert_eq!(mode_after, Language::Korean, "{layout:?}");
            if layout == KeyboardLayout::SebeolFinal {
                let (marked, mode_after) = type_on(lexicon, layout, Language::Korean, "mmB");
                assert_eq!(marked, "ㅎㅎ?", "{layout:?}");
                assert_eq!(mode_after, Language::Korean);
            }
            for (keys, expected) in english {
                let (document, mode_after) = type_on(lexicon, layout, Language::Korean, keys);
                assert_eq!(document, expected, "{layout:?} {keys}");
                if keys.chars().any(|character| character.is_ascii_alphabetic()) {
                    assert_eq!(mode_after, Language::English, "{layout:?} {keys}");
                }
            }
        }
        let dubeol = [
            ("gg.", "ㅎㅎ."),
            ("ggg.", "ㅎㅎㅎ."),
            ("zz.", "ㅋㅋ."),
            ("bb.", "ㅠㅠ."),
            ("nn.", "ㅜㅜ."),
            ("dd.", "ㅇㅇ."),
            ("mm.", "ㅡㅡ."),
        ];
        for (keys, expected) in dubeol {
            let (document, mode_after) = type_on(lexicon, KeyboardLayout::Dubeol, Language::Korean, keys);
            assert_eq!(document, expected, "dubeol {keys}");
            assert_eq!(mode_after, Language::Korean, "dubeol {keys}");
        }
        // English mode still treats the period as the start of a label.
        for (keys, expected) in [("jj.", "jj."), ("mm.", "mm."), ("jjs ", "jjs ")] {
            let (document, mode_after) = type_on(lexicon, KeyboardLayout::Sebeol390, Language::English, keys);
            assert_eq!(document, expected, "english {keys}");
            assert_eq!(mode_after, Language::English, "english {keys}");
        }
    }

    // A dictionary spelling of the same keys is still English. `mm` is not in
    // the bundled lists; adding it must keep `mm.` from becoming ㅎㅎ.
    let custom = Arc::new(Lexicon::new(&["mm", "wsl"], &["한글"]));
    let (known, mode_after) = type_on(&custom, KeyboardLayout::Sebeol390, Language::Korean, "mm.");
    assert_eq!(known, "mm.");
    assert_eq!(mode_after, Language::English);
    let (wsl, mode_after) = type_on(&custom, KeyboardLayout::Sebeol390, Language::Korean, "wsl.");
    assert_eq!(wsl, "wsl.");
    assert_eq!(mode_after, Language::English);
    let (unknown, mode_after) = type_on(&custom, KeyboardLayout::Sebeol390, Language::Korean, "xx.");
    assert_eq!(unknown, "ㄱㄱ.");
    assert_eq!(mode_after, Language::Korean);
}

/// Uppercase letters whose Korean reading is punctuation rather than a digit
/// or a jamo. On 390 that is the moved symbols ! ; < > / '.
fn shifted_symbol_keys(layout: KeyboardLayout) -> Vec<(char, char)> {
    ('A'..='Z')
        .filter_map(|key| {
            let atom = layout.atom(key);
            let KeyOutput::Character(symbol) = atom.korean else { return None };
            if key.is_ascii_uppercase() && !symbol.is_alphabetic() && !symbol.is_numeric() {
                Some((key, symbol))
            } else {
                None
            }
        })
        .collect()
}

/// Shift+B is `!` on 세벌식 390. An all-uppercase run is an acronym, so `BB`
/// and `BBB` were read as Latin BB and BBB. The same reading caught every
/// other moved symbol key (T Y P G H are ; < > / '). On 최종, B N M are
/// ?, -, and a double quote. `.` and `?` are the same glyph in both 390
/// readings, so a repeat commits one mark at a time and never becomes that acronym.
#[test]
fn repeated_shifted_symbols_stay_punctuation() {
    let lexicons = [
        Arc::new(Lexicon::load(&common::resources()).unwrap()),
        Arc::new(
            Lexicon::load_for_keyboard_files(
                &common::keyboard_resources().join("keyboard-english.txt"),
                &common::keyboard_resources().join("keyboard-korean-valid.txt"),
                &common::resources().join("korean-words.txt"),
            )
            .unwrap(),
        ),
    ];
    let layouts: [(KeyboardLayout, &[_]); 2] =
        [(KeyboardLayout::Sebeol390, &['B', 'G', 'H', 'P', 'T', 'Y']), (KeyboardLayout::SebeolFinal, &['B', 'M', 'N'])];
    assert!(shifted_symbol_keys(KeyboardLayout::Dubeol).is_empty());

    for lexicon in &lexicons {
        for (layout, expected_keys) in layouts {
            let found = shifted_symbol_keys(layout);
            assert_eq!(found.iter().map(|(key, _)| *key).collect::<Vec<_>>(), expected_keys, "{layout:?}");
            for (key, symbol) in found {
                for count in 1..=3 {
                    let keys: String = std::iter::repeat(key).take(count).collect();
                    let expected: String = std::iter::repeat(symbol).take(count).collect();
                    let (document, mode_after) = type_on(lexicon, layout, Language::Korean, &keys);
                    assert_eq!(document, expected, "{layout:?} {keys}");
                    assert_eq!(mode_after, Language::Korean, "{layout:?} {keys}");
                    let (spaced, mode_after) = type_on(lexicon, layout, Language::Korean, &format!("{keys} "));
                    assert_eq!(spaced, format!("{expected} "), "{layout:?} {keys}");
                    assert_eq!(mode_after, Language::Korean, "{layout:?} {keys} space");
                }
                let twice: String = std::iter::repeat(key).take(2).collect();
                let twice_symbol: String = std::iter::repeat(symbol).take(2).collect();
                let thrice: String = std::iter::repeat(key).take(3).collect();
                let thrice_symbol: String = std::iter::repeat(symbol).take(3).collect();
                // The mark stays in composition, so a following acronym can
                // still replace it. A following syllable does not.
                let (open, _) = type_on(lexicon, layout, Language::Korean, &twice);
                assert_eq!(open, twice_symbol, "{layout:?}");
                for (prefix, hangul) in [("jvf", "와"), ("00", "ㅋㅋ"), ("mm", "ㅎㅎ")] {
                    let (two, mode_after) = type_on(lexicon, layout, Language::Korean, &format!("{prefix}{twice}"));
                    assert_eq!(two, format!("{hangul}{twice_symbol}"), "{layout:?} {prefix}");
                    assert_eq!(mode_after, Language::Korean, "{layout:?} {prefix}");
                    let (three, mode_after) = type_on(lexicon, layout, Language::Korean, &format!("{prefix}{thrice}"));
                    assert_eq!(three, format!("{hangul}{thrice_symbol}"), "{layout:?} {prefix}");
                    assert_eq!(mode_after, Language::Korean, "{layout:?} {prefix}");
                }
                let (followed, mode_after) = type_on(lexicon, layout, Language::Korean, &format!("{twice}kf"));
                assert_eq!(followed, format!("{twice_symbol}가"), "{layout:?} {key}");
                assert_eq!(mode_after, Language::Korean, "{layout:?} {key}");
                let (stopped, mode_after) = type_on(lexicon, layout, Language::Korean, &format!("{twice}."));
                assert_eq!(stopped, format!("{twice_symbol}."), "{layout:?} {key}");
                assert_eq!(mode_after, Language::Korean, "{layout:?} {key}.");
                // English mode still emits the shifted letter.
                let (english, mode_after) = type_on(lexicon, layout, Language::English, &thrice);
                assert_eq!(english, thrice, "{layout:?}");
                assert_eq!(mode_after, Language::English, "{layout:?}");
            }
        }

        // 390 `!` grows one mark at a time and stays replaceable.
        let mut session = Session::with_options(
            Arc::clone(lexicon),
            SessionOptions { layout: KeyboardLayout::Sebeol390, ..SessionOptions::default() },
        );
        for (count, key) in (1..=3).zip("BBB".chars()) {
            session.input_char(key);
            let expected = "!".repeat(count);
            assert_eq!(session.document(), expected);
            assert_eq!(session.preedit(), expected);
            assert_eq!(session.mode(), Language::Korean);
        }
        let steps = step_documents(lexicon, KeyboardLayout::Sebeol390, "BBB");
        assert_eq!(steps, ["!", "!!", "!!!"]);

        // `.` and `?` match in both 390 readings, so they never form BB.
        for keys in ["...", "???", "..", "??"] {
            let (document, mode_after) = type_on(lexicon, KeyboardLayout::Sebeol390, Language::Korean, keys);
            assert_eq!(document, keys, "{keys}");
            assert_eq!(mode_after, Language::Korean, "{keys}");
        }

        // A different letter is still the acronym or the capitalized word.
        for (keys, expected) in [("HP", "HP"), ("BBC", "BBC"), ("TTY", "TTY"), ("OK", "95"), ("DJI", "DJI")] {
            let (document, _) = type_on(lexicon, KeyboardLayout::Sebeol390, Language::Korean, keys);
            assert_eq!(document, expected, "{keys}");
        }
        for (keys, expected) in [("Hello", "Hello"), ("TV", "TV")] {
            let (document, mode_after) = type_on(lexicon, KeyboardLayout::Sebeol390, Language::Korean, keys);
            assert_eq!(document, expected, "{keys}");
            assert_eq!(mode_after, Language::English, "{keys}");
        }
        // Unshifted p is ㅍ. The command `pp` is not the `>` key.
        if lexicon.is_english_word("pp") {
            let (command, mode_after) = type_on(lexicon, KeyboardLayout::Sebeol390, Language::Korean, "pp");
            assert_eq!(command, "pp");
            assert_eq!(mode_after, Language::English);
        }
    }

    // The symbol run wins even when those letters are dictionary words.
    let custom = Arc::new(Lexicon::new(&["bb", "bbb", "pp", "tt", "hh", "gg", "yy"], &["한글"]));
    for (keys, expected) in [
        ("B", "!"),
        ("BB", "!!"),
        ("BBB", "!!!"),
        ("PP", ">>"),
        ("TT", ";;"),
        ("jvfBBB", "와!!!"),
        ("00BBB", "ㅋㅋ!!!"),
    ] {
        let (document, mode_after) = type_on(&custom, KeyboardLayout::Sebeol390, Language::Korean, keys);
        assert_eq!(document, expected, "{keys}");
        assert_eq!(mode_after, Language::Korean, "{keys}");
    }
    let (english, mode_after) = type_on(&custom, KeyboardLayout::Sebeol390, Language::English, "BBB");
    assert_eq!(english, "BBB");
    assert_eq!(mode_after, Language::English);
    let (acronym, _) = type_on(&custom, KeyboardLayout::Sebeol390, Language::Korean, "BBC");
    assert_eq!(acronym, "BBC");
}

/// `y s h g s` is ys는 on 세벌식. y is choseong ㄹ and s is jongseong ㄴ,
/// so the pair is not a syllable, and hgs is the particle 는. A bare
/// choseong outscored the letter y and left s as the only English key,
/// which committed ㄹs는. The same shape is ys은 and ys가. A choseong that
/// does join (ㄹ는, 가는, 차) and a real acronym (ktx는) stay as they were.
#[test]
fn stranded_choseong_joins_the_english_letter_before_a_particle() {
    let lexicons = [
        Arc::new(Lexicon::load(&common::resources()).unwrap()),
        Arc::new(
            Lexicon::load_for_keyboard_files(
                &common::keyboard_resources().join("keyboard-english.txt"),
                &common::keyboard_resources().join("keyboard-korean-valid.txt"),
                &common::resources().join("korean-words.txt"),
            )
            .unwrap(),
        ),
    ];
    let joined = [
        ("yshgs", "ys는"),
        ("yshgs ", "ys는 "),
        ("yshgs.", "ys는."),
        ("ysjgs ", "ys은 "),
        ("yskf ", "ys가 "),
        ("ywhgs ", "yw는 "),
    ];
    let unchanged = [
        ("yhgs ", "ㄹ는 "),
        ("kfhgs ", "가는 "),
        ("ktxhgs ", "ktx는 "),
        ("mmhgs ", "ㅎㅎ는 "),
        ("ofhgs ", "차는 "),
        ("tohgs ", "to는 "),
    ];
    for lexicon in &lexicons {
        for layout in [KeyboardLayout::Sebeol390, KeyboardLayout::SebeolFinal] {
            for (keys, expected) in joined {
                let (document, mode_after) = type_on(lexicon, layout, Language::Korean, keys);
                assert_eq!(document, expected, "{layout:?} {keys}");
                assert_eq!(mode_after, Language::Korean, "{layout:?} {keys}");
            }
            for (keys, expected) in unchanged {
                let (document, _) = type_on(lexicon, layout, Language::Korean, keys);
                assert_eq!(document, expected, "{layout:?} {keys}");
            }
            // English mode already prefers the letter y, so the same keys
            // are ys는 and the mode stays English.
            let (english, mode_after) = type_on(lexicon, layout, Language::English, "yshgs ");
            assert_eq!(english, "ys는 ", "{layout:?}");
            assert_eq!(mode_after, Language::English, "{layout:?}");
        }
    }
}

/// `u i` is ㄷㅁ on 세벌식. Both keys are initials, so the pair is not a
/// syllable. A bare choseong outscores its letter — the same scoring that
/// left ㄹs는 before `ys는` — and the jamo run then keeps ㄷㅁ. Shift+U is a
/// digit, so the abbreviation UI can only be typed in lowercase, and
/// `is_abbreviation` never sees it. Read those initials as `ui`. An ordinary
/// prefix (`ou` inside `out`, `ki` inside `kin`) stays jamo until the word
/// is known. A doubled consonant (ㄸ), a chat mark (ㄱㅅ, ㅎㅎ), a repeated
/// jamo (ㅊㅊ), and a real syllable (다) stay Korean.
#[test]
fn two_initials_that_spell_an_abbreviation_switch_to_english() {
    let lexicons = [
        Arc::new(Lexicon::load(&common::resources()).unwrap()),
        Arc::new(
            Lexicon::load_for_keyboard_files(
                &common::keyboard_resources().join("keyboard-english.txt"),
                &common::keyboard_resources().join("keyboard-korean-valid.txt"),
                &common::resources().join("korean-words.txt"),
            )
            .unwrap(),
        ),
    ];
    for lexicon in &lexicons {
        assert!(lexicon.is_abbreviation("UI"));
        assert!(!lexicon.is_abbreviation("ui"));
        assert!(!lexicon.is_english_word("ui"));
        for layout in [KeyboardLayout::Sebeol390, KeyboardLayout::SebeolFinal] {
            let steps = step_documents(lexicon, layout, "ui");
            assert_eq!(steps, ["ㄷ", "ui"], "{layout:?}");
            let mut session =
                Session::with_options(Arc::clone(lexicon), SessionOptions { layout, ..SessionOptions::default() });
            session.input_char('u');
            let switched = session.input_char('i');
            assert!(switched.did_auto_convert, "{layout:?}");
            assert_eq!(session.document(), "ui", "{layout:?}");
            // A prefix does not confirm the mode. The next word still starts
            // in Korean; only the open token is Latin.
            assert_eq!(session.mode(), Language::Korean, "{layout:?}");
            session.input_char(' ');
            assert_eq!(session.document(), "ui ", "{layout:?}");
            assert_eq!(session.mode(), Language::Korean, "{layout:?}");

            // The same keys continue a longer dictionary word without showing ㄷㅁ.
            assert_eq!(step_documents(lexicon, layout, "uigur"), ["ㄷ", "ui", "uig", "uigu", "uigur"], "{layout:?}");
            let (committed, mode_after) = type_on(lexicon, layout, Language::Korean, "uigur ");
            assert_eq!(committed, "uigur ", "{layout:?}");
            assert_eq!(mode_after, Language::English, "{layout:?}");

            // Shift+Space after the conversion restores the jamo and holds it.
            let mut undo =
                Session::with_options(Arc::clone(lexicon), SessionOptions { layout, ..SessionOptions::default() });
            undo.input_char('u');
            undo.input_char('i');
            undo.toggle();
            assert_eq!(undo.document(), "ㄷㅁ", "{layout:?}");
            undo.input_char('f');
            assert_eq!(undo.document(), "ㄷ마", "{layout:?}");

            for (keys, expected) in [
                ("uu", "ㄸ"),
                ("kk", "ㄲ"),
                ("ll", "ㅉ"),
                ("nn", "ㅆ"),
                ("kn", "ㄱㅅ"),
                ("mm", "ㅎㅎ"),
                ("jj", "ㅇㅇ"),
                ("hh", "ㄴㄴ"),
                ("00", "ㅋㅋ"),
                ("j0", "ㅇㅋ"),
                ("oo", "ㅊㅊ"),
                ("ii", "ㅁㅁ"),
                ("jm", "ㅇㅎ"),
                ("uf", "다"),
                ("ufjgz ", "다음 "),
                ("mfskbx ", "한국 "),
                ("uif", "ㄷ마"),
                ("uihgs ", "ui는 "),
                ("yshgs ", "ys는 "),
                ("uk", "uk"),
                ("ou", "ㅊㄷ"),
                ("out", "out"),
                ("ki", "ㄱㅁ"),
                ("kin", "kin"),
                ("ml", "ㅎㅈ"),
            ] {
                let (document, _) = type_on(lexicon, layout, Language::Korean, keys);
                assert_eq!(document, expected, "{layout:?} {keys}");
            }

            let (english, mode_after) = type_on(lexicon, layout, Language::English, "ui");
            assert_eq!(english, "ui", "{layout:?}");
            assert_eq!(mode_after, Language::English, "{layout:?}");
        }

        // Two-set `u` and `i` are vowels. A lone vowel is not a choseong, so
        // the buffer is already Latin and the existing prefix rule reads `ui`.
        // A real syllable on the same layout stays Hangul.
        let (dubeol, _) = type_on(lexicon, KeyboardLayout::Dubeol, Language::Korean, "ui");
        assert_eq!(dubeol, "ui");
        let (syllable, mode_after) = type_on(lexicon, KeyboardLayout::Dubeol, Language::Korean, "rk ");
        assert_eq!(syllable, "가 ");
        assert_eq!(mode_after, Language::Korean);
    }

    let mut manual = Session::with_options(
        Arc::clone(&lexicons[0]),
        SessionOptions { auto_switch: false, ..SessionOptions::default() },
    );
    manual.input_char('u');
    manual.input_char('i');
    assert_eq!(manual.document(), "ㄷㅁ");

    // A prefix alone is not enough: uigur makes ui a prefix, and ㄷㅁ stays.
    // The abbreviation UI is what reads the two initials as Latin. know and
    // mummy must not turn the chat marks ㄱㅅ and ㅎㅎ into Latin.
    let prefix_only = Arc::new(Lexicon::new(&["uigur", "out", "know", "mummy"], &["다음"]));
    let (prefix, mode_after) = type_on(&prefix_only, KeyboardLayout::Sebeol390, Language::Korean, "ui");
    assert_eq!(prefix, "ㄷㅁ");
    assert_eq!(mode_after, Language::Korean);
    let abbreviated = Arc::new(seto_core::Lexicon::from_words(seto_core::LexiconWords {
        abbreviations: &["UI"],
        korean: &["다음"],
        ..Default::default()
    }));
    let (known, _) = type_on(&abbreviated, KeyboardLayout::Sebeol390, Language::Korean, "ui");
    assert_eq!(known, "ui");
    for (keys, expected) in [("kn", "ㄱㅅ"), ("mm", "ㅎㅎ"), ("ou", "ㅊㄷ"), ("ufjgz ", "다음 ")] {
        let (document, _) = type_on(&prefix_only, KeyboardLayout::Sebeol390, Language::Korean, keys);
        assert_eq!(document, expected, "{keys}");
    }
}

/// Shift+U is 7 on 390, and `k r` is 개. `ukr` is only a prefix of
/// ukrainian, so the English-mode word used to stay `Ukr`: the counter
/// exception ran only after the word had already started in Korean, and the
/// prefix check then rejected the number. A finished English word (Ind,
/// Open, Our) still wins. Typing on into ukrainian puts the letters back.
#[test]
fn shift_digit_and_counter_switches_from_english_mode() {
    let lexicons = [
        Arc::new(Lexicon::load(&common::resources()).unwrap()),
        Arc::new(
            Lexicon::load_for_keyboard_files(
                &common::keyboard_resources().join("keyboard-english.txt"),
                &common::keyboard_resources().join("keyboard-korean-valid.txt"),
                &common::resources().join("korean-words.txt"),
            )
            .unwrap(),
        ),
    ];
    for lexicon in &lexicons {
        assert!(lexicon.is_english_prefix("ukr"), "ukr prefixes ukrainian");
        assert!(!lexicon.is_english_word("ukr"));
        assert!(lexicon.is_english_word("ukrainian"));
        assert!(lexicon.is_english_word("ind"));
        assert!(lexicon.is_english_word("open"));
        assert!(lexicon.is_english_word("our"));
        assert!(!lexicon.is_english_word("int"));
        assert!(lexicon.is_english_prefix("int"));

        for (keys, expected) in [
            ("Ukr", "7개"),
            ("Ukr ", "7개 "),
            ("Ukrhgs ", "7개는 "),
            ("Mkr", "1개"),
            ("Mkr ", "1개 "),
            (">iea", "3명"),
            (">iea ", "3명 "),
            ("Uiea ", "7명 "),
        ] {
            let (document, _) = type_on(lexicon, KeyboardLayout::Sebeol390, Language::English, keys);
            assert_eq!(document, expected, "english {keys}");
            let (korean_mode, _) = type_on(lexicon, KeyboardLayout::Sebeol390, Language::Korean, keys);
            assert_eq!(korean_mode, expected, "korean {keys}");
        }

        // 최종 puts 6 on U. The same counter keys still follow the digit.
        let (final_layout, _) = type_on(lexicon, KeyboardLayout::SebeolFinal, Language::English, "Ukr ");
        assert_eq!(final_layout, "6개 ");
        // Two-set Shift+U is a vowel, not a digit, so the prefix stays Latin.
        let (dubeol, _) = type_on(lexicon, KeyboardLayout::Dubeol, Language::English, "Ukr ");
        assert_eq!(dubeol, "Ukr ");

        let mut session = Session::with_options(
            Arc::clone(lexicon),
            SessionOptions { mode: Language::English, ..SessionOptions::default() },
        );
        let mut steps = Vec::new();
        let mut converted = false;
        for key in "Ukr".chars() {
            let update = session.input_char(key);
            converted |= update.did_auto_convert;
            steps.push(session.document());
        }
        assert_eq!(steps, ["U", "Uk", "7개"]);
        assert!(converted);
        assert_eq!(session.mode(), Language::English);

        // The rest of ukrainian is a real word. The counter reading does not stick.
        let (word, mode_after) = type_on(lexicon, KeyboardLayout::Sebeol390, Language::English, "Ukrainian ");
        assert_eq!(word, "Ukrainian ");
        assert_eq!(mode_after, Language::English);
        // mur is a prefix of murder, the same shape as ukr. The counter 대
        // shows, then the next letter returns to the prefix, and the finished
        // word stays English. 8 is not a letter, so 대의 commits 1대의.
        let steps = step_documents_in(lexicon, KeyboardLayout::Sebeol390, Language::English, "Murj8 ");
        assert_eq!(steps, ["M", "Mu", "1대", "Murj", "1대의", "1대의 "]);
        let (murder, mode_after) = type_on(lexicon, KeyboardLayout::Sebeol390, Language::English, "Murder ");
        assert_eq!(murder, "Murder ");
        assert_eq!(mode_after, Language::English);
        let steps = step_documents_in(lexicon, KeyboardLayout::Sebeol390, Language::English, "Ukrainian");
        assert_eq!(steps[2], "7개");
        assert_eq!(*steps.last().unwrap(), "Ukrainian");

        for (keys, expected) in [
            ("Ind ", "Ind "),
            ("Open ", "Open "),
            ("Int ", "Int "),
            ("Our ", "Our "),
            ("Ok ", "Ok "),
            ("My ", "My "),
            ("Kub ", "Kub "),
            ("Kubernetes ", "Kubernetes "),
            ("ui ", "ui "),
            ("uk ", "uk "),
            ("BB ", "BB "),
            ("BBB ", "BBB "),
        ] {
            let (document, mode_after) = type_on(lexicon, KeyboardLayout::Sebeol390, Language::English, keys);
            assert_eq!(document, expected, "{keys}");
            assert_eq!(mode_after, Language::English, "{keys}");
        }

        // Korean mode still prefers the counter over the English word, and the
        // recent readings stay put: ys는, lowercase ui/uk, repeated !.
        for (keys, expected) in [
            ("Ind ", "8시 "),
            ("Our ", "9대 "),
            ("Olfa ", "9장 "),
            ("Open ", "Open "),
            ("Int ", "Int "),
            ("Kub ", "Kub "),
            ("ui", "ui"),
            ("uk", "uk"),
            ("yshgs ", "ys는 "),
            ("BB", "!!"),
            ("BBB", "!!!"),
            ("BB ", "!! "),
        ] {
            let (document, _) = type_on(lexicon, KeyboardLayout::Sebeol390, Language::Korean, keys);
            assert_eq!(document, expected, "korean {keys}");
        }
    }
}

fn step_documents_in(lexicon: &Arc<Lexicon>, layout: KeyboardLayout, mode: Language, keys: &str) -> Vec<String> {
    let mut session =
        Session::with_options(Arc::clone(lexicon), SessionOptions { layout, mode, ..SessionOptions::default() });
    let mut steps = Vec::new();
    for key in keys.chars() {
        session.input_char(key);
        steps.push(session.document());
    }
    steps
}

fn step_documents(lexicon: &Arc<Lexicon>, layout: KeyboardLayout, keys: &str) -> Vec<String> {
    let mut session =
        Session::with_options(Arc::clone(lexicon), SessionOptions { layout, ..SessionOptions::default() });
    let mut steps = Vec::new();
    for key in keys.chars() {
        session.input_char(key);
        steps.push(session.document());
    }
    steps
}
