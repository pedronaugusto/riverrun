"use strict";
// The page's front of a story's one session: it draws what the player tells and hands back what the reader answers,
// as the rows a player types. The story's words are put in the page as text and never as markup.
(() => {
  const main = document.querySelector("main");
  const back = document.getElementById("back");
  const again = document.getElementById("again");
  const place = "riverrun:" + main.dataset.story;
  const inFile = (id) => Uint8Array.from(atob(document.getElementById(id).textContent), (c) => c.charCodeAt(0));

  let player;
  // a telling is its seed and what was answered, in order
  let seed = 0;
  let rows = [];

  const make = (name, kind, words) => {
    const e = document.createElement(name);
    if (kind) e.className = kind;
    if (words) e.append(words);
    return e;
  };

  // ---- the player: bytes into its memory, and what it told out of it

  const hand = (bytes) => {
    const at = player.room(bytes.length) >>> 0;
    if (at === 0) throw new Error("out of memory");
    new Uint8Array(player.memory.buffer, at, bytes.length).set(bytes);
  };
  const told = (done) => {
    if (!done) throw new Error("out of memory");
    return JSON.parse(new TextDecoder().decode(new Uint8Array(player.memory.buffer, player.told() >>> 0, player.toldLen())));
  };
  const begin = () => {
    const parts = [inFile("graph"), inFile("words"), inFile("start")];
    const all = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
    let at = 0;
    for (const p of parts) {
      all.set(p, at);
      at += p.length;
    }
    hand(all);
    return told(player.begin(parts[0].length, parts[1].length, seed));
  };
  const take = (row) => {
    hand(new TextEncoder().encode(row));
    return told(player.take());
  };

  // ---- kept in the browser, where it lets a page keep anything

  const keep = () => {
    try {
      localStorage.setItem(place, JSON.stringify({ seed, rows }));
    } catch { /* a telling is then not kept */ }
  };
  const kept = () => {
    try {
      const was = JSON.parse(localStorage.getItem(place));
      if (was && Number.isInteger(was.seed) && Array.isArray(was.rows) && was.rows.every((r) => typeof r === "string")) return was;
    } catch { /* nothing kept that can be read */ }
    return null;
  };

  // ---- what was told, drawn

  const runs = (to, list) => {
    for (const run of list) {
      if (run.marks.length === 0) {
        to.append(run.text);
        continue;
      }
      const span = make("span", "", run.text);
      for (const m of run.marks) span.setAttribute("data-mark-" + m.key, m.values.join(", "));
      to.append(span);
    }
  };
  const tags = (to, list) => {
    for (const t of list) to.setAttribute("data-tag-" + t.key, t.values.join(", "));
  };
  // Where the flow now is, on the whole page.
  const heading = (at) => {
    for (const name of main.getAttributeNames()) if (name.startsWith("data-tag-")) main.removeAttribute(name);
    main.dataset.section = at.name;
    tags(main, at.tags);
  };
  const line = (event) => {
    const p = make("p");
    p.dir = "auto";
    p.dataset.section = event.section;
    tags(p, event.tags);
    if (event.name) {
      p.append(make("span", "speaker", event.name), event.how ? " (" + event.how + "): " : ": ");
    }
    runs(p, event.runs);
    return p;
  };
  const button = (row, words) => {
    const b = make("button", "", words);
    b.type = "button";
    b.value = row;
    b.addEventListener("click", () => answer(row));
    return b;
  };
  const offered = (list) => {
    const ol = make("ol", "choices");
    ol.setAttribute("role", "list");
    for (const c of list) {
      const b = button(c.row, "");
      b.dir = "auto";
      b.disabled = !c.open;
      tags(b, c.tags);
      runs(b, c.runs);
      const li = make("li");
      li.append(b);
      ol.append(li);
    }
    return ol;
  };
  const asked = (asks) => {
    const form = make("form");
    const several = asks.values.length > 0 && asks.kind !== "set_of";
    const what = make(several ? "p" : "label", "", "The game decides: " + asks.what);
    what.lang = "en";
    form.append(what);
    if (several) {
      what.id = "asked";
      form.setAttribute("role", "group");
      form.setAttribute("aria-labelledby", "asked");
      for (const v of asks.values) form.append(button(v, v));
    } else {
      what.htmlFor = "outcome";
      const input = make("input");
      input.id = "outcome";
      input.autocomplete = "off";
      if (asks.kind === "int") input.inputMode = "numeric";
      if (asks.kind === "set_of") input.placeholder = asks.values.join(", ");
      const give = make("button", "", "Answer");
      give.lang = "en";
      form.append(input, give);
      form.addEventListener("submit", (e) => {
        e.preventDefault();
        answer(asks.kind === "text" ? "\"" + input.value + "\"" : input.value.trim() || "none");
      });
    }
    const refused = make("p", "refused");
    refused.setAttribute("role", "alert");
    form.append(refused);
    return form;
  };

  // A stretch told, from one answer to the next.
  const show = (screen, chosen, reading) => {
    const section = make("section");
    if (chosen) section.append(chosen);
    if (screen.at) heading(screen.at);
    for (const event of screen.told) {
      if (event.is === "line") section.append(line(event));
      if (event.is === "news") section.append(make("p", "news", event.name));
      if (event.is === "stopped") {
        const p = make("p", "stopped", "The story stopped: " + event.name + ".");
        p.lang = "en";
        section.append(p);
      }
    }
    if (screen.waits === "choice") section.append(offered(screen.choices));
    if (screen.asks) section.append(asked(screen.asks));
    if (screen.waits === "end") {
      const end = make("p", "end", "The end");
      end.lang = "en";
      section.append(end);
    }
    main.append(section);
    back.hidden = rows.length === 0;
    again.hidden = rows.length === 0;
    if (!reading) return;
    const first = section.querySelector("p:not(.chosen):not(.refused), button:not(:disabled), input");
    if (!first) return;
    if (first.tagName === "P") first.tabIndex = -1;
    first.focus({ preventScroll: true });
    section.scrollIntoView({ block: "start" });
  };

  // What the reader chose, in the words it was offered in, its buttons put away.
  const settled = (row) => {
    const last = main.lastElementChild;
    const p = make("p", "chosen");
    p.dir = "auto";
    const b = Array.from(last.querySelectorAll("button")).find((x) => x.value === row);
    if (b) p.append(...b.cloneNode(true).childNodes);
    else p.append(row);
    for (const e of last.querySelectorAll(".choices, form")) e.remove();
    return p;
  };

  const answer = (row) => {
    guarded(() => {
      const screen = take(row);
      if (screen.refused !== undefined) {
        const why = main.lastElementChild.querySelector(".refused");
        if (why) why.textContent = screen.refused;
        return;
      }
      rows.push(row);
      keep();
      show(screen, settled(row), true);
    });
  };

  const guarded = (act) => {
    try {
      act();
    } catch (e) {
      const p = make("p", "stopped", "This page cannot go on: " + e.message);
      p.lang = "en";
      p.setAttribute("role", "alert");
      main.append(p);
    }
  };

  back.addEventListener("click", () => {
    guarded(() => {
      const screen = take(":back");
      if (screen.refused !== undefined) return;
      rows.pop();
      keep();
      // what the answer before told is told again
      main.lastElementChild.remove();
      const before = main.lastElementChild;
      const chosen = before.querySelector(".chosen");
      before.remove();
      show(screen, chosen, true);
    });
  });
  again.addEventListener("click", () => {
    if (!confirm("Start again from the beginning?")) return;
    guarded(() => {
      fresh();
      show(begin(), null, true);
      keep();
    });
  });
  document.addEventListener("keydown", (e) => {
    // a key held down answers once
    if (e.repeat || !/^[1-9]$/.test(e.key) || e.ctrlKey || e.metaKey || e.altKey || e.target instanceof HTMLInputElement) return;
    const b = main.querySelector("section:last-child .choices li:nth-child(" + e.key + ") > button");
    if (b && !b.disabled) b.click();
  });

  const fresh = () => {
    seed = crypto.getRandomValues(new Uint32Array(1))[0];
    rows = [];
    main.replaceChildren();
  };

  WebAssembly.instantiate(inFile("player"), {}).then((made) => {
    guarded(() => {
      player = made.instance.exports;
      const was = kept();
      fresh();
      if (was) seed = was.seed >>> 0;
      show(begin(), null, false);
      for (const row of was ? was.rows : []) {
        const screen = take(row);
        if (screen.refused !== undefined) break;
        rows.push(row);
        show(screen, settled(row), false);
      }
      if (rows.length > 0) main.lastElementChild.scrollIntoView({ block: "start" });
    });
  }, (e) => guarded(() => {
    throw e;
  }));
})();
