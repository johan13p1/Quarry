"use strict";

/* Die Oberfläche fragt ihren Zustand beim Server nach und zeichnet ihn.
 * Sie hält selbst nichts fest: Was auf dem Bildschirm steht, ist immer das,
 * was der Server zuletzt gesagt hat. */

const $ = (id) => document.getElementById(id);

let state = null;
let pulling = null;

// --- Zahlen, wie Quarry sie schreibt ------------------------------------

/** 32768 → „32.8k“, 262144 → „262.1k“. Wie Tokens.short in Quarry. */
function shortTokens(count) {
  if (!count) return null;
  if (count < 1000) return String(count);
  const trim = (value, suffix) => {
    const rounded = Math.round(value * 10) / 10;
    return (Number.isInteger(rounded) ? rounded : rounded.toFixed(1)) + suffix;
  };
  const thousands = count / 1000;
  // Erst umschalten, wenn das gerundete k auch wirklich unter 1000 bleibt.
  if (thousands < 999.95) return trim(thousands, "k");
  return trim(count / 1e6, "M");
}

/** Platte, nicht Arbeitsspeicher — beim Laden kommt noch Kontext dazu. */
function fileSize(bytes) {
  if (!bytes) return null;
  const gb = bytes / 1e9;
  return gb >= 1 ? `${gb.toFixed(2)} GB` : `${Math.round(bytes / 1e6)} MB`;
}

// --- Meldungen ----------------------------------------------------------

let toastTimer = null;
function toast(message, kind) {
  const node = $("toast");
  node.textContent = message;
  node.className = "toast" + (kind === "warn" ? " warn" : "");
  node.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { node.hidden = true; }, 2600);
}

async function copy(text, said) {
  try {
    await navigator.clipboard.writeText(text);
    toast(said);
  } catch {
    toast("Could not reach the clipboard.", "warn");
  }
}

// --- Zustand holen ------------------------------------------------------

async function load(path, options) {
  const response = await fetch(path || "/ui/state", options);
  if (!response.ok) throw new Error(`The outpost answered ${response.status}`);
  return response.json();
}

async function refresh(path, options) {
  try {
    state = await load(path, options);
    render();
  } catch (error) {
    toast(String(error.message || error), "warn");
  }
}

// --- Zeichnen -----------------------------------------------------------

function render() {
  if (!state) return;

  // Zustand
  const up = state.ollama;
  $("statusDot").className = "dot " + (up ? "on" : "off");
  $("statusLabel").textContent = up
    ? (state.ollamaVersion ? `Ollama is running · ${state.ollamaVersion}` : "Ollama is running")
    : "Ollama is not running";
  $("ollamaHint").hidden = up;

  $("dName").textContent = state.name;
  $("dAddress").textContent = (state.addresses && state.addresses[0]) || `port ${state.port}`;
  const models = state.models || [];
  const loaded = models.filter((m) => m.loaded).length;
  $("dModels").textContent = !up
    ? "—"
    : models.length === 0
      ? "none pulled yet"
      : `${models.length} on disk${loaded ? ` · ${loaded} in memory` : ""}`;

  const hw = state.hardware || {};
  const memory = hw.memoryMB ? `${Math.round(hw.memoryMB / 1024)} GB RAM` : null;
  $("dHardware").textContent = [memory, hw.cpus ? `${hw.cpus} cores` : null]
    .filter(Boolean).join(" · ") || "—";

  // Kopplung
  $("pairCode").textContent = state.code || "······";

  // Netz
  renderFirewall();
  const list = $("addresses");
  list.replaceChildren();
  for (const address of state.addresses || []) {
    const item = document.createElement("li");
    item.textContent = address;
    item.title = "Copy";
    item.onclick = () => copy(address, "Address copied");
    list.append(item);
  }

  // Modelle
  renderModels(models, up);

  // Feineinstellungen
  if (document.activeElement !== $("nameField")) $("nameField").value = state.name;
  $("dConfig").textContent = state.configPath;
  $("dPort").textContent = String(state.port);
}

function renderFirewall() {
  const wall = state.firewall || {};
  const icon = $("wallIcon").firstElementChild;
  if (wall.present) {
    icon.setAttribute("href", "#g-check");
    $("wallIcon").style.color = "var(--added)";
    $("wallLabel").textContent = "The port is open for your home network";
    $("wallBtn").hidden = true;
    $("wallHint").hidden = true;
    $("wallCmdWrap").hidden = true;
    return;
  }

  icon.setAttribute("href", "#g-warning");
  $("wallIcon").style.color = "var(--warning)";
  $("wallLabel").textContent = "Windows is still blocking the port";
  $("wallBtn").hidden = false;
  $("wallHint").hidden = false;
  $("wallHint").textContent = wall.elevated
    ? "Quarry cannot reach this machine until the port is open."
    : "Opening a port needs administrator rights. Run this in an "
      + "administrator PowerShell, then press Refresh:";
  $("wallCmdWrap").hidden = wall.elevated || !wall.command;
  $("wallCmd").textContent = wall.command || "";
}

function renderModels(models, up) {
  const list = $("modelList");
  list.replaceChildren();

  if (!up) {
    list.append(note("Nothing to show while Ollama is stopped."));
    return;
  }
  if (models.length === 0) {
    list.append(note("No models on this machine yet. Fetch one below — "
      + "qwen3:8b is a good first one."));
    return;
  }

  for (const model of models) {
    const row = document.createElement("div");
    row.className = "model";

    const icon = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    icon.setAttribute("class", "ic");
    icon.setAttribute("viewBox", "0 0 16 16");
    const use = document.createElementNS("http://www.w3.org/2000/svg", "use");
    use.setAttribute("href", "#g-model");
    icon.append(use);
    row.append(icon);

    const text = document.createElement("div");
    text.className = "model-text";
    const name = document.createElement("span");
    name.className = "model-name";
    name.textContent = model.name.replace(/:latest$/, "");
    const detail = document.createElement("span");
    detail.className = "model-detail";
    const context = shortTokens(model.contextTokens);
    detail.textContent = [
      model.parameterSize,
      model.quantization,
      fileSize(model.size),
      context ? `${context} context` : null,
    ].filter(Boolean).join(" · ");
    text.append(name, detail);
    row.append(text);

    const spacer = document.createElement("span");
    spacer.className = "spacer";
    row.append(spacer);

    // Ohne Werkzeuge kann der Agent-Modus mit dem Modell nichts anfangen.
    // Das gehört in die Zeile, bevor jemand es drüben auswählt.
    if (model.capabilities && !model.capabilities.includes("tools")) {
      row.append(chip("no tools", "warn",
        "Chat only — this model does not take tool calls, so agent mode has nothing to hand it."));
    }
    if (model.loaded) {
      row.append(chip("in memory", "on", "Loaded and answering right away"));
    }

    const remove = document.createElement("button");
    remove.className = "icon-btn";
    remove.title = "Remove from this machine";
    remove.innerHTML = '<svg class="ic sm" viewBox="0 0 16 16"><use href="#g-trash"/></svg>';
    remove.onclick = () => removeModel(model.name);
    row.append(remove);

    list.append(row);
  }
}

function chip(label, kind, help) {
  const node = document.createElement("span");
  node.className = "chip" + (kind ? ` ${kind}` : "");
  node.textContent = label;
  if (help) node.title = help;
  return node;
}

function note(message) {
  const card = document.createElement("div");
  card.className = "card empty";
  const text = document.createElement("p");
  text.className = "hint";
  text.textContent = message;
  card.append(text);
  return card;
}

// --- Handlungen ---------------------------------------------------------

const post = (path, body) => ({
  method: "POST",
  headers: body ? { "content-type": "application/json" } : undefined,
  body: body ? JSON.stringify(body) : undefined,
});

$("refreshBtn").onclick = async () => {
  const button = $("refreshBtn");
  button.disabled = true;
  button.textContent = "Looking …";
  $("statusDot").className = "dot busy";
  await refresh("/ui/refresh", post());
  button.disabled = false;
  button.textContent = "Refresh";
};

$("copyCodeBtn").onclick = () => copy(state.code, "Code copied");

$("newCodeBtn").onclick = async () => {
  await refresh("/ui/code", post());
  toast("New code");
};

$("copyCmdBtn").onclick = () => copy($("wallCmd").textContent, "Command copied");

$("wallBtn").onclick = async () => {
  try {
    const result = await load("/ui/firewall", post());
    if (result.error) {
      toast(result.error, "warn");
    } else {
      toast("The port is open");
    }
    await refresh();
  } catch (error) {
    toast(String(error.message || error), "warn");
  }
};

$("nameBtn").onclick = async () => {
  await refresh("/ui/name", post({ name: $("nameField").value }));
  toast("Renamed");
};

$("newTokenBtn").onclick = async () => {
  if (!confirm("Replace the key? Every Mac paired right now will have to pair again.")) return;
  await refresh("/ui/token", post());
  toast("New key — pair your Macs again");
};

async function removeModel(name) {
  if (!confirm(`Remove ${name} from this machine? The download is gone until you fetch it again.`)) return;
  const result = await load("/ui/delete", post({ model: name }));
  if (result.error) {
    toast(result.error, "warn");
    return;
  }
  state = result;
  render();
  toast("Removed");
}

$("quitBtn").onclick = async () => {
  if (!confirm("Stop Outpost? Quarry will not reach this machine until you start it again.")) return;
  try {
    await fetch("/ui/quit", post());
  } catch {
    // Ein Abbruch hier heißt, dass Outpost schon weg ist — das war ja das Ziel.
  }
  document.body.innerHTML =
    '<main class="page"><header class="head"><h1>Outpost stopped</h1>'
    + '<p class="sub">Quarry can no longer reach this machine. '
    + 'Start Quarry Outpost again to bring it back.</p></header></main>';
};

// --- Herunterladen mit Fortschritt --------------------------------------

$("pullBtn").onclick = () => {
  if (pulling) {
    pulling.close();
    finishPull("Stopped");
    return;
  }
  const name = $("pullName").value.trim();
  if (!name) {
    toast("Which model?", "warn");
    return;
  }
  startPull(name);
};

$("pullName").addEventListener("keydown", (event) => {
  if (event.key === "Enter") $("pullBtn").click();
});

function startPull(name) {
  $("pullProgress").hidden = false;
  $("pullBar").style.width = "0%";
  $("pullStatus").textContent = "starting …";
  $("pullBtn").textContent = "Stop";
  $("pullName").disabled = true;

  pulling = new EventSource(`/ui/pull?model=${encodeURIComponent(name)}`);

  pulling.addEventListener("progress", (event) => {
    const step = JSON.parse(event.data);
    // Ollama meldet erst Schichten, dann das Prüfen. Nur wo es eine
    // Gesamtgröße gibt, lässt sich ein Balken zeichnen.
    if (step.total > 0) {
      const share = Math.min(100, (step.completed / step.total) * 100);
      $("pullBar").style.width = `${share}%`;
      $("pullStatus").textContent =
        `${step.status} — ${fileSize(step.completed) || "0 MB"} of ${fileSize(step.total)}`;
    } else {
      $("pullStatus").textContent = step.status;
    }
  });

  pulling.addEventListener("done", async () => {
    $("pullBar").style.width = "100%";
    finishPull("Fetched");
    $("pullName").value = "";
    await refresh();
  });

  pulling.addEventListener("failed", (event) => {
    finishPull(null);
    toast(JSON.parse(event.data).error || "The download failed.", "warn");
  });

  pulling.onerror = () => {
    // EventSource meldet auch das reguläre Ende der Leitung als Fehler.
    // Steht der Balken auf 100, war es das Ende und nicht ein Abbruch.
    if (pulling) finishPull(null);
  };
}

function finishPull(message) {
  if (pulling) {
    pulling.close();
    pulling = null;
  }
  $("pullBtn").textContent = "Fetch";
  $("pullName").disabled = false;
  setTimeout(() => { $("pullProgress").hidden = true; }, 1200);
  if (message) toast(message);
}

// --- Lauf ---------------------------------------------------------------

refresh();
// Der Zustand kann sich ohne Zutun ändern: Ollama wird gestartet, ein
// Modell wird anderswo geladen. Alle fünf Sekunden nachsehen reicht dafür
// und kostet auf demselben Rechner nichts.
setInterval(() => { if (!pulling) refresh(); }, 5000);
