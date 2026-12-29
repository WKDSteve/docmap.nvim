// Start-up code: the call below belongs to no function.
import { invoke } from "@tauri-apps/api/core";
import { load } from "./api.js";

export function start() {
  return load();
}

invoke("load_note");
