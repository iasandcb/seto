mod common;

use seto_core::{FieldEdit, Language, Lexicon, Session, SessionOptions};
use std::sync::Arc;

fn lexicon() -> Arc<Lexicon> {
    Arc::new(Lexicon::load(&common::resources()).expect("Resources lexicon"))
}

fn session() -> Session {
    Session::new(lexicon())
}

#[test]
fn reset_discards_hangul_preedit_and_keeps_korean_mode() {
    let mut session = session();
    session.input_char('k');
    session.input_char('f');
    assert_eq!(session.preedit(), "가");
    assert_eq!(session.mode(), Language::Korean);
    let update = session.reset();
    assert_eq!(update.mode, Language::Korean);
    assert_eq!(update.preedit, "");
    assert!(matches!(update.field, FieldEdit::Mark { text } if text.is_empty()));
    assert_eq!(session.preedit(), "");
    assert!(!session.has_open_word());
    assert_eq!(session.document(), "");
    session.input_char('k');
    assert_eq!(session.preedit(), "ㄱ");
    assert_eq!(session.mode(), Language::Korean);
}

#[test]
fn reset_keeps_english_mode_and_already_inserted_text() {
    let mut session = session();
    session.force_mode(Language::English);
    session.input_char('h');
    session.input_char('i');
    session.input_char(' ');
    assert_eq!(session.document(), "hi ");
    session.input_char('k');
    let update = session.reset();
    assert_eq!(update.mode, Language::English);
    assert_eq!(session.mode(), Language::English);
    assert!(!session.has_open_word());
    assert!(session.document().starts_with("hi "));
    let kept = session.document();
    session.input_char('f');
    assert!(session.document().starts_with(&kept));
    assert_eq!(session.mode(), Language::English);
}

#[test]
fn reset_clears_undo_so_toggle_only_flips_the_mode() {
    let mut session = session();
    session.force_mode(Language::English);
    for key in "kvaj5".chars() {
        session.input_char(key);
    }
    assert_eq!(session.document(), "공유", "{}", session.debug_line());
    assert_eq!(session.mode(), Language::Korean);

    let mut restored = Session::new(lexicon());
    restored.force_mode(Language::English);
    for key in "kvaj5".chars() {
        restored.input_char(key);
    }
    restored.toggle();
    assert_ne!(restored.document(), "공유", "toggle should undo the automatic conversion");

    let update = session.reset();
    assert_eq!(update.mode, Language::Korean);
    assert!(!session.has_open_word());
    // The converted reading was still marked, so reset drops it instead of committing.
    assert_eq!(session.document(), "");
    let flipped = session.toggle();
    assert_eq!(flipped.mode, Language::English);
    assert_eq!(session.document(), "");
}

#[test]
fn reset_without_composing_drops_the_buffered_syllable() {
    let mut session = Session::with_options(lexicon(), SessionOptions::default());
    session.set_composing(false, false);
    session.input_char('k');
    session.input_char('f');
    assert_eq!(session.preedit(), "가");
    let update = session.reset();
    assert!(matches!(update.field, FieldEdit::None));
    assert_eq!(session.preedit(), "");
    assert!(!session.has_open_word());
    assert_eq!(session.mode(), Language::Korean);
}

#[test]
fn discard_still_clears_preedit_for_existing_callers() {
    let mut session = session();
    session.input_char('k');
    let update = session.discard();
    assert!(matches!(update.field, FieldEdit::Mark { text } if text.is_empty()));
    assert_eq!(session.preedit(), "");
    assert_eq!(session.mode(), Language::Korean);
}
