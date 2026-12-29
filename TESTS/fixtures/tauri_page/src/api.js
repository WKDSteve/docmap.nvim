// The frontend half: every call goes by the name of a command.
import { invoke } from "@tauri-apps/api/core";

export function save(text) {
  return invoke("save_note", { text });
}

export function load() {
  return invoke("load_note");
}
