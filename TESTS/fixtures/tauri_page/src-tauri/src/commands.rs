//! The backend half: the commands the frontend calls by name.

/// Writes the note.
#[tauri::command]
pub fn save_note(text: String) {
    store(text);
}

/// Reads the note.
#[tauri::command]
pub fn load_note() -> String {
    String::new()
}

fn store(_text: String) {}
