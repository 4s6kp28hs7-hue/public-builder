import Foundation

// The extensions of the Marketplace (included in the app). Every one is plain JavaScript
// with a header: @name, @id, @description, @icon, @color and its @setting lines.

extension ExtensionGallery {
    static let sources: [String] = [
        MarkItDownExtension.source,
        """
        // @name Error Lens
        // @id idle.error-lens
        // @description Shows the error message right on the line where it happened, highlighted.
        // @author Idle Pro
        // @version 1.3.0
        // @icon exclamationmark.bubble
        // @color #F14C4C
        // @setting color text = #F14C4C | Color of the message (hex)
        // @setting prefix text = ● | Symbol before the message
        function activate(idle) {
            idle.onDidRunFinish(function (run) {
                if (!run.file) return;
                if (run.success || !run.line) { idle.editor.setDecorations(run.file, []); return; }
                idle.editor.setDecorations(run.file, [{ line: run.line, text: idle.config.get("prefix") + " " + run.error,
                                                         color: idle.config.get("color") }]);
            });
            idle.onDidChangeText(function (file) { idle.editor.setDecorations(file, []); });
        }
        """,
        """
        // @name Error Sound
        // @id idle.error-sound
        // @description Plays a sound (and a vibration) every time your program ends with an error. Pick the sound, or use your own file.
        // @author Idle Pro
        // @version 2.1.0
        // @icon speaker.wave.2
        // @color #CCA700
        // @setting sound choice:error,alert,ding,pop,tweet,click,bell,chime,horn,glass,swoosh,fanfare,voice,file = error | Sound on errors
        // @setting file text = error.mp3 | Your sound file, in Files › Idle › Extensions › Error Sound or in your folder (when Sound is "file")
        // @setting voice text = Oops! | What the voice says (when Sound is "voice")
        // @setting haptic bool = true | Vibrate too
        // @setting onSuccess bool = false | Also a sound when it works
        function activate(idle) {
            function play(kind) {
                var s = idle.config.get("sound");
                if (kind === "ok") { idle.audio.play("success"); return; }
                if (s === "file") idle.audio.playFile(idle.config.get("file"));
                else if (s === "voice") idle.audio.speak(idle.config.get("voice"));
                else idle.audio.play(s);
            }
            idle.onDidRunFinish(function (run) {
                if (!run.success) { play("error"); if (idle.config.get("haptic")) idle.haptic("error"); }
                else if (idle.config.get("onSuccess")) play("ok");
            });
            idle.commands.registerCommand("errorSound.test", "Error Sound: Play the Sound", function () { play("error"); });
        }
        """,
        """
        // @name Bruh Sound Effect
        // @id idle.bruh
        // @description Says "bruh" when your code crashes. Put bruh.mp3 in Files › Idle › Extensions › Bruh Sound Effect (or in your folder) to use your own sound.
        // @author Idle Pro
        // @version 2.2.0
        // @icon face.dashed
        // @color #B180D7
        // @setting phrase text = bruh | What it says
        // @setting file text = bruh.mp3 | Your sound file, in Files › Idle › Extensions › Bruh Sound Effect or in your folder (used if it exists)
        function activate(idle) {
            idle.onDidRunFinish(function (run) {
                if (run.success) return;
                var f = idle.config.get("file");
                if (idle.audio.hasFile(f)) idle.audio.playFile(f); else idle.audio.speak(idle.config.get("phrase"));
            });
        }
        """,
        """
        // @name Confetti
        // @id idle.confetti
        // @description A celebration when a program runs without errors. You earned it.
        // @author Idle Pro
        // @version 1.1.0
        // @icon party.popper
        // @color #89D185
        // @setting effect choice:confetti,fireworks,shake = confetti | The effect
        // @setting sound bool = false | Play a fanfare too
        function activate(idle) {
            idle.onDidRunFinish(function (run) {
                if (!run.success) return;
                idle.window.effect(idle.config.get("effect"));
                idle.haptic("success");
                if (idle.config.get("sound")) idle.audio.play("fanfare");
            });
        }
        """,
        """
        // @name Word Count
        // @id idle.word-count
        // @description Lines, words and characters of the open file in the status bar.
        // @author Idle Pro
        // @version 1.2.0
        // @icon textformat.123
        // @color #519ABA
        // @setting show choice:both,lines,words,characters = both | What to show
        function activate(idle) {
            function update() {
                if (!idle.editor.getFileName()) { idle.window.removeStatusBarItem("wc"); return; }
                var t = idle.editor.getText();
                var words = (t.match(/\\S+/g) || []).length;
                var lines = t.length ? t.split("\\n").length : 0;
                var show = idle.config.get("show"), text;
                function count(n, one) { return n + " " + one + (n === 1 ? "" : "s"); }
                if (show === "lines") text = count(lines, "line");
                else if (show === "words") text = count(words, "word");
                else if (show === "characters") text = count(t.length, "character");
                else text = count(lines, "line") + ", " + count(words, "word");
                idle.window.setStatusBarItem("wc", text, count(t.length, "character"), "");
            }
            idle.onDidChangeText(update);
            idle.onDidChangeActiveEditor(update);
            idle.config.onDidChange(update);
            update();
        }
        """,
        """
        // @name TODO Tree
        // @id idle.todo-tree
        // @description Finds every TODO, FIXME and HACK in the folder: pick one to jump to it.
        // @author Idle Pro
        // @version 1.1.0
        // @icon checklist
        // @color #E2C08D
        // @setting tags text = TODO,FIXME,HACK,BUG,NOTE | Words to look for (comma separated)
        function activate(idle) {
            function scan() {
                var tags = idle.config.get("tags").split(",").map(function (s) { return s.trim(); }).filter(Boolean);
                var re = new RegExp("\\\\b(" + tags.join("|") + ")\\\\b:?\\\\s*(.*)");
                var found = [];
                idle.workspace.files().forEach(function (f) {
                    idle.workspace.read(f).split("\\n").forEach(function (line, i) {
                        var m = line.match(re);
                        if (m) found.push({ file: f, line: i + 1, text: m[1] + ": " + m[2] });
                    });
                });
                return found;
            }
            function count() {
                var n = scan().length;
                idle.window.setStatusBarItem("todo", "☑ " + n, n + " TODO in the folder", "todoTree.list");
            }
            idle.commands.registerCommand("todoTree.list", "TODO Tree: Show TODOs", function () {
                var items = scan();
                if (!items.length) { idle.window.showInformationMessage("No TODO in the folder."); return; }
                idle.window.showQuickPick(items.map(function (t) { return t.text + "  —  " + t.file + ":" + t.line; }),
                    "Pick a TODO", function (i) { if (i !== null) idle.editor.open(items[i].file, items[i].line); });
            });
            idle.onDidSave(count);
            idle.config.onDidChange(count);
            count();
        }
        """,
        """
        // @name Pomodoro
        // @id idle.pomodoro
        // @description A focus timer in the status bar, then a break. Tap it to start or stop.
        // @author Idle Pro
        // @version 1.1.0
        // @icon timer
        // @color #F48771
        // @setting work number = 25 | Minutes of work
        // @setting rest number = 5 | Minutes of break
        function activate(idle) {
            var left = 0, timer = 0, onBreak = false;
            function mins(k) { return Math.max(1, Math.round(idle.config.get(k))) * 60; }
            function show() {
                if (!timer) { idle.window.setStatusBarItem("p", "🍅 Start", "Start a Pomodoro", "pomodoro.toggle"); return; }
                var m = Math.floor(left / 60), s = left % 60;
                idle.window.setStatusBarItem("p", (onBreak ? "☕ " : "🍅 ") + m + ":" + (s < 10 ? "0" : "") + s, "Tap to stop", "pomodoro.toggle");
            }
            function tick() {
                left -= 1;
                if (left <= 0) {
                    onBreak = !onBreak;
                    left = onBreak ? mins("rest") : mins("work");
                    idle.audio.play("fanfare");
                    idle.window.showInformationMessage(onBreak ? "Time for a break!" : "Back to work!");
                }
                show();
            }
            idle.commands.registerCommand("pomodoro.toggle", "Pomodoro: Start / Stop", function () {
                if (timer) { clearInterval(timer); timer = 0; } else { onBreak = false; left = mins("work"); timer = setInterval(tick, 1000); }
                show();
            });
            show();
        }
        """,
        """
        // @name File Header
        // @id idle.file-header
        // @description A command that writes a comment with the file name, the author and the date at the top.
        // @author Idle Pro
        // @version 1.1.0
        // @icon doc.badge.plus
        // @color #6D8086
        // @setting author text = Me | Your name
        // @setting extra text =  | Another line (course, project…), empty = none
        function activate(idle) {
            idle.commands.registerCommand("fileHeader.insert", "File Header: Insert Header", function () {
                var name = idle.editor.getFileName();
                if (!name) return;
                var lang = idle.editor.getLanguage();
                var c = (lang === "python" || lang === "shell") ? "# " : (lang === "sql" ? "-- " : "// ");
                var lines = [name, "Author: " + idle.config.get("author"), "Date: " + new Date().toLocaleDateString()];
                if (idle.config.get("extra")) lines.push(idle.config.get("extra"));
                var header = lang === "html" ? "<!-- " + lines.join(" · ") + " -->\\n"
                                             : lines.map(function (l) { return c + l; }).join("\\n") + "\\n\\n";
                idle.editor.setText(header + idle.editor.getText());
            });
        }
        """,
        """
        // @name Coding Time
        // @id idle.coding-time
        // @description How long you have been writing code today, in the status bar.
        // @author Idle Pro
        // @version 1.0.1
        // @icon clock
        // @color #4FA3F7
        function activate(idle) {
            var today = new Date().toDateString();
            if (idle.storage.get("day") !== today) { idle.storage.set("day", today); idle.storage.set("seconds", "0"); }
            var seconds = parseInt(idle.storage.get("seconds") || "0", 10), last = 0;
            function show() {
                var h = Math.floor(seconds / 3600), m = Math.floor(seconds / 60) % 60;
                idle.window.setStatusBarItem("t", "⏱ " + (h ? h + "h " : "") + m + "m", "Coding time today", "");
            }
            idle.onDidChangeText(function () { last = Date.now(); });
            setInterval(function () {
                if (Date.now() - last < 60000) { seconds += 10; idle.storage.set("seconds", String(seconds)); show(); }
            }, 10000);
            show();
        }
        """,
        """
        // @name Power Mode
        // @id idle.power-mode
        // @description Sparks fly from the cursor while you type, and the window shakes on combos. Pure style.
        // @author Idle Pro
        // @version 1.0.0
        // @icon bolt.fill
        // @color #F14C4C
        // @setting shake bool = true | Shake the window on combos
        // @setting combo number = 25 | Keys for a combo
        // @setting sound bool = false | A click on every key
        function activate(idle) {
            var combo = 0, lastKey = 0;
            idle.onDidType(function () {
                var now = Date.now();
                combo = now - lastKey < 1500 ? combo + 1 : 1;
                lastKey = now;
                idle.window.effect("sparks");
                if (idle.config.get("sound")) idle.audio.play("tock");
                var every = Math.max(5, idle.config.get("combo"));
                if (combo % every === 0) {
                    if (idle.config.get("shake")) idle.window.effect("shake");
                    idle.window.setStatusBarItem("combo", "🔥 Combo " + combo, "Power Mode", "");
                }
            });
            setInterval(function () {
                if (Date.now() - lastKey > 2500 && combo) { combo = 0; idle.window.removeStatusBarItem("combo"); }
            }, 1000);
        }
        """,
        """
        // @name Pets
        // @id idle.pets
        // @description A pixel pet lives over the status bar: it walks, sits, falls asleep when you stop typing, jumps when you tap it, cheers when your code works and is sad on errors. Throw it the ball, or give it a treat!
        // @author Idle Pro
        // @version 2.1.0
        // @icon pawprint.fill
        // @color #E2C08D
        // @setting pet choice:dog,cat,fox,duck,claude = dog | Your pet
        // @setting name text = Biscotto | Its name
        // @setting talk bool = true | Little comments on your runs
        function activate(idle) {
            var happy = ["Nice!", "It works! 🎉", "You're on fire!", "Good human."];
            var sad = ["Oops…", "Don't give up!", "Read the last line of the error.", "We'll fix it together."];
            var pets = ["♥", "Hi!", "More code, please.", "Ball? 🎾"];
            function show() { idle.window.showPet(idle.config.get("pet"), idle.config.get("name")); }
            function pick(a) { return a[Math.floor(Math.random() * a.length)]; }
            idle.onDidRunFinish(function (run) {
                idle.window.petReact(run.success ? "happy" : "sad");
                if (idle.config.get("talk")) idle.window.petSay(run.success ? pick(happy) : pick(sad));
            });
            idle.onDidTapPet(function () { if (idle.config.get("talk")) idle.window.petSay(pick(pets)); });
            idle.config.onDidChange(show);
            idle.commands.registerCommand("pets.throwBall", "Pets: Throw the Ball", function () { idle.window.petThrowBall(); });
            idle.commands.registerCommand("pets.treat", "Pets: Give a Treat", function () { idle.window.petReact("treat"); });
            idle.commands.registerCommand("pets.sleep", "Pets: Put to Sleep", function () { idle.window.petReact("sleep"); });
            show();
        }
        """,
        """
        // @name Rubber Duck Debugging
        // @id idle.rubber-duck
        // @description A duck that reads your errors and tells you, in plain words, what probably went wrong.
        // @author Idle Pro
        // @version 1.1.0
        // @icon bubble.left.and.bubble.right
        // @color #CCA700
        // @setting voice bool = false | Read the hint aloud
        // @setting language choice:English,Italiano = English | Language
        function activate(idle) {
            var hints = {
                NameError: ["A name isn't defined: check the spelling, or define it before you use it.",
                            "Un nome non è definito: controlla come l'hai scritto o definiscilo prima di usarlo."],
                SyntaxError: ["The code isn't valid Python: look for a missing ':', bracket or quote.",
                              "Il codice non è Python valido: cerca un ':' , una parentesi o una virgoletta mancante."],
                IndentationError: ["The spaces at the start of the line don't match the block.",
                                   "Gli spazi all'inizio della riga non tornano con il blocco."],
                TypeError: ["You mixed types (like a str + an int) or called something with the wrong arguments.",
                            "Hai mescolato tipi (es. str + int) o chiamato qualcosa con argomenti sbagliati."],
                IndexError: ["You asked for a position the list doesn't have: remember they start at 0.",
                             "Hai chiesto una posizione che la lista non ha: si parte da 0."],
                KeyError: ["That key isn't in the dictionary: use .get() or check it with 'in'.",
                           "Quella chiave non c'è nel dizionario: usa .get() o controlla con 'in'."],
                ValueError: ["The type is right but the value isn't (like int('ciao')).",
                             "Il tipo va bene ma il valore no (es. int('ciao'))."],
                ZeroDivisionError: ["You divided by zero: check the divisor first.",
                                    "Hai diviso per zero: controlla prima il divisore."],
                AttributeError: ["That object doesn't have this method or attribute: check its type.",
                                 "Quell'oggetto non ha questo metodo o attributo: controlla il suo tipo."],
                ModuleNotFoundError: ["The module isn't installed: try installing it from the Python panel.",
                                      "Il modulo non è installato: prova a installarlo dal pannello Python."],
                RecursionError: ["The function calls itself forever: is the base case missing?",
                                 "La funzione chiama se stessa all'infinito: manca il caso base?"]
            };
            idle.window.showPet("duck", "Duck");
            idle.onDidRunFinish(function (run) {
                if (run.success) { idle.window.petReact("happy"); idle.window.petSay("Quack! ✓"); return; }
                var lang = idle.config.get("language") === "Italiano" ? 1 : 0;
                var name = (run.error.match(/([A-Za-z]+Error)/) || [])[1];
                var text = hints[name] ? hints[name][lang] : (lang ? "Spiegami la riga " + run.line + " ad alta voce…" : "Explain line " + run.line + " to me, out loud…");
                idle.window.petReact("sad");
                idle.window.petSay("🦆 " + text);
                if (idle.config.get("voice")) idle.audio.speak(text, lang ? "it-IT" : "en-US");
            });
            idle.onDidTapPet(function () { idle.window.petSay("Quack. Tell me what the code should do."); });
        }
        """,
        """
        // @name Motivator
        // @id idle.motivator
        // @description Words of encouragement after errors, and a cheer after a streak of good runs.
        // @author Idle Pro
        // @version 1.0.0
        // @icon hand.thumbsup
        // @color #89D185
        // @setting language choice:English,Italiano = English | Language
        // @setting speak bool = false | Say it aloud
        function activate(idle) {
            var en = ["Every bug you fix makes you better.", "Errors are just hints.", "Take a breath, read the last line of the error.", "You've got this!"];
            var it = ["Ogni bug risolto ti rende più bravo.", "Gli errori sono solo indizi.", "Respira e leggi l'ultima riga dell'errore.", "Ce la fai!"];
            var streak = 0;
            idle.onDidRunFinish(function (run) {
                var ita = idle.config.get("language") === "Italiano";
                var msg;
                if (run.success) {
                    streak += 1;
                    if (streak % 5 !== 0) return;
                    msg = ita ? streak + " esecuzioni senza errori di fila! 🔥" : streak + " clean runs in a row! 🔥";
                } else {
                    streak = 0;
                    var list = ita ? it : en;
                    msg = list[Math.floor(Math.random() * list.length)];
                }
                idle.window.showInformationMessage(msg);
                if (idle.config.get("speak")) idle.audio.speak(msg, ita ? "it-IT" : "en-US");
            });
        }
        """,
        """
        // @name Daily Goal
        // @id idle.daily-goal
        // @description Set how many lines you want to write today: a progress bar in the status bar and confetti when you get there.
        // @author Idle Pro
        // @version 1.0.0
        // @icon target
        // @color #F48771
        // @setting goal number = 100 | Lines to write per day
        function activate(idle) {
            var today = new Date().toDateString();
            if (idle.storage.get("day") !== today) { idle.storage.set("day", today); idle.storage.set("lines", "0"); idle.storage.set("done", ""); }
            var written = parseInt(idle.storage.get("lines") || "0", 10);
            var sizes = {};
            function show() {
                var goal = Math.max(1, idle.config.get("goal"));
                var pct = Math.min(1, written / goal), filled = Math.round(pct * 8);
                var bar = "▰▰▰▰▰▰▰▰".slice(0, filled) + "▱▱▱▱▱▱▱▱".slice(filled);
                idle.window.setStatusBarItem("goal", bar + " " + written + "/" + goal, "Daily Goal", "");
                if (written >= goal && !idle.storage.get("done")) {
                    idle.storage.set("done", "1");
                    idle.window.effect("confetti");
                    idle.window.showInformationMessage("Daily goal reached: " + goal + " lines! 🎯");
                }
            }
            idle.onDidChangeText(function (file) {
                var n = idle.editor.getText().split("\\n").length;
                if (sizes[file] !== undefined && n > sizes[file]) { written += n - sizes[file]; idle.storage.set("lines", String(written)); }
                sizes[file] = n;
                show();
            });
            idle.onDidChangeActiveEditor(function (file) { if (file) sizes[file] = idle.editor.getText().split("\\n").length; });
            idle.config.onDidChange(show);
            show();
        }
        """,
        """
        // @name Bookmarks
        // @id idle.bookmarks
        // @description Mark lines with a bookmark and jump back to them later, in any file.
        // @author Idle Pro
        // @version 1.0.0
        // @icon bookmark.fill
        // @color #4FA3F7
        function activate(idle) {
            function load() { try { return JSON.parse(idle.storage.get("marks") || "[]"); } catch (e) { return []; } }
            function save(m) { idle.storage.set("marks", JSON.stringify(m)); paint(); }
            function paint() {
                var marks = load(), byFile = {};
                marks.forEach(function (m) { (byFile[m.file] = byFile[m.file] || []).push({ line: m.line, text: "🔖", color: "#4FA3F7" }); });
                idle.workspace.files().forEach(function (f) { idle.editor.setDecorations(f, byFile[f] || []); });
                idle.window.setStatusBarItem("bm", "🔖 " + marks.length, "Bookmarks", "bookmarks.list");
            }
            idle.commands.registerCommand("bookmarks.toggle", "Bookmarks: Toggle Bookmark", function () {
                var f = idle.editor.getFileName(), l = idle.editor.getCursorLine(), marks = load();
                var i = marks.findIndex(function (m) { return m.file === f && m.line === l; });
                if (i >= 0) marks.splice(i, 1); else marks.push({ file: f, line: l, text: (idle.editor.getText().split("\\n")[l - 1] || "").trim() });
                save(marks);
            });
            idle.commands.registerCommand("bookmarks.list", "Bookmarks: List All", function () {
                var marks = load();
                if (!marks.length) { idle.window.showInformationMessage("No bookmarks: use 'Bookmarks: Toggle Bookmark'."); return; }
                idle.window.showQuickPick(marks.map(function (m) { return m.file + ":" + m.line + "  " + m.text; }), "Go to bookmark",
                    function (i) { if (i !== null) idle.editor.open(marks[i].file, marks[i].line); });
            });
            idle.commands.registerCommand("bookmarks.clear", "Bookmarks: Clear All", function () { save([]); });
            idle.onDidChangeActiveEditor(paint);
            paint();
        }
        """,
        """
        // @name Better Comments
        // @id idle.better-comments
        // @description Colorful labels next to comments that start with !, ?, TODO, * or //: alerts, questions, highlights.
        // @author Idle Pro
        // @version 1.0.0
        // @icon text.bubble
        // @color #98C379
        function activate(idle) {
            var kinds = [
                { re: /^(#|\\/\\/|--)\\s*!/, text: "⚠ alert", color: "#F14C4C" },
                { re: /^(#|\\/\\/|--)\\s*\\?/, text: "? question", color: "#3498DB" },
                { re: /^(#|\\/\\/|--)\\s*TODO/i, text: "☐ todo", color: "#FF8C00" },
                { re: /^(#|\\/\\/|--)\\s*\\*/, text: "★ highlight", color: "#98C379" },
                { re: /^(#\\s*#|\\/\\/\\s*\\/\\/)/, text: "struck", color: "#808080" }
            ];
            function paint(file) {
                if (!file) return;
                var out = [];
                idle.editor.getText().split("\\n").forEach(function (line, i) {
                    var t = line.trim();
                    for (var k = 0; k < kinds.length; k++) if (kinds[k].re.test(t)) { out.push({ line: i + 1, text: kinds[k].text, color: kinds[k].color }); break; }
                });
                idle.editor.setDecorations(file, out);
            }
            idle.onDidChangeText(paint);
            idle.onDidChangeActiveEditor(paint);
            paint(idle.editor.getFileName());
        }
        """,
        """
        // @name Trailing Spaces
        // @id idle.trailing-spaces
        // @description Shows the spaces left at the end of the lines, and removes them on save if you want.
        // @author Idle Pro
        // @version 1.0.0
        // @icon arrow.right.to.line
        // @color #F14C4C
        // @setting onSave bool = false | Remove them when saving
        function activate(idle) {
            function lines() { return idle.editor.getText().split("\\n"); }
            function paint(file) {
                if (!file) return;
                var out = [];
                lines().forEach(function (l, i) { if (/[ \\t]+$/.test(l)) out.push({ line: i + 1, text: "␣ trailing space", color: "#F14C4C" }); });
                idle.editor.setDecorations(file, out);
            }
            function trim() {
                var t = idle.editor.getText(), n = t.replace(/[ \\t]+$/gm, "");
                if (n !== t) idle.editor.setText(n);
            }
            idle.commands.registerCommand("trailingSpaces.delete", "Trailing Spaces: Delete", trim);
            idle.onDidSave(function (f) { if (idle.config.get("onSave") && f === idle.editor.getFileName()) trim(); });
            idle.onDidChangeText(paint);
            idle.onDidChangeActiveEditor(paint);
        }
        """,
        """
        // @name Change Case
        // @id idle.change-case
        // @description Turns the selected text into camelCase, snake_case, CONSTANT_CASE, kebab-case, Title Case and more.
        // @author Idle Pro
        // @version 1.0.0
        // @icon textformat
        // @color #C586C0
        function activate(idle) {
            function words(s) {
                return s.replace(/([a-z0-9])([A-Z])/g, "$1 $2").replace(/[_\\-.\\s]+/g, " ").trim().toLowerCase().split(" ").filter(Boolean);
            }
            var cases = {
                "camelCase": function (w) { return w.map(function (x, i) { return i ? x[0].toUpperCase() + x.slice(1) : x; }).join(""); },
                "PascalCase": function (w) { return w.map(function (x) { return x[0].toUpperCase() + x.slice(1); }).join(""); },
                "snake_case": function (w) { return w.join("_"); },
                "CONSTANT_CASE": function (w) { return w.join("_").toUpperCase(); },
                "kebab-case": function (w) { return w.join("-"); },
                "Title Case": function (w) { return w.map(function (x) { return x[0].toUpperCase() + x.slice(1); }).join(" "); },
                "lower case": function (w) { return w.join(" "); },
                "UPPER CASE": function (w) { return w.join(" ").toUpperCase(); }
            };
            var names = Object.keys(cases);
            idle.commands.registerCommand("changeCase.pick", "Change Case: Pick a Case", function () {
                var sel = idle.editor.getSelection();
                if (!sel) { idle.window.showInformationMessage("Select some text first."); return; }
                var w = words(sel);
                idle.window.showQuickPick(names.map(function (n) { return n + "   →   " + cases[n](w); }), "Change case of the selection",
                    function (i) { if (i !== null) idle.editor.replaceSelection(cases[names[i]](w)); });
            });
        }
        """,
        """
        // @name Sort Lines
        // @id idle.sort-lines
        // @description Sort the selected lines (or the whole file): A→Z, Z→A, by length, unique, shuffle, reverse.
        // @author Idle Pro
        // @version 1.0.0
        // @icon arrow.up.arrow.down
        // @color #519ABA
        function activate(idle) {
            var ways = {
                "Ascending (A→Z)": function (l) { return l.slice().sort(function (a, b) { return a.localeCompare(b); }); },
                "Descending (Z→A)": function (l) { return l.slice().sort(function (a, b) { return b.localeCompare(a); }); },
                "By length": function (l) { return l.slice().sort(function (a, b) { return a.length - b.length; }); },
                "Unique (remove duplicates)": function (l) { return l.filter(function (x, i) { return l.indexOf(x) === i; }); },
                "Reverse": function (l) { return l.slice().reverse(); },
                "Shuffle": function (l) { var a = l.slice(); for (var i = a.length - 1; i > 0; i--) { var j = Math.floor(Math.random() * (i + 1)); var t = a[i]; a[i] = a[j]; a[j] = t; } return a; }
            };
            var names = Object.keys(ways);
            idle.commands.registerCommand("sortLines.pick", "Sort Lines: Sort…", function () {
                idle.window.showQuickPick(names, "How to sort", function (i) {
                    if (i === null) return;
                    var sel = idle.editor.getSelection();
                    if (sel) idle.editor.replaceSelection(ways[names[i]](sel.split("\\n")).join("\\n"));
                    else idle.editor.setText(ways[names[i]](idle.editor.getText().split("\\n")).join("\\n"));
                });
            });
        }
        """,
        """
        // @name Python Snippets
        // @id idle.python-snippets
        // @description Ready pieces of Python: classes, loops, try/except, main, input with checks, file reading, dataclass…
        // @author Idle Pro
        // @version 1.0.0
        // @icon curlybraces
        // @color #3572A5
        function activate(idle) {
            var s = {
                "if __name__ == '__main__'": "def main():\\n    pass\\n\\n\\nif __name__ == \\"__main__\\":\\n    main()\\n",
                "class": "class Name:\\n    def __init__(self, value):\\n        self.value = value\\n\\n    def __repr__(self):\\n        return f\\"Name({self.value!r})\\"\\n",
                "dataclass": "from dataclasses import dataclass\\n\\n\\n@dataclass\\nclass Point:\\n    x: float = 0\\n    y: float = 0\\n",
                "for with index": "for i, item in enumerate(items):\\n    print(i, item)\\n",
                "while with input check": "while True:\\n    text = input(\\"Number: \\")\\n    try:\\n        n = int(text)\\n        break\\n    except ValueError:\\n        print(\\"Not a number, try again.\\")\\n",
                "try / except / finally": "try:\\n    pass\\nexcept Exception as e:\\n    print(\\"Error:\\", e)\\nfinally:\\n    pass\\n",
                "read a file": "with open(\\"data.txt\\", encoding=\\"utf-8\\") as f:\\n    for line in f:\\n        print(line.strip())\\n",
                "write a file": "with open(\\"out.txt\\", \\"w\\", encoding=\\"utf-8\\") as f:\\n    f.write(\\"hello\\\\n\\")\\n",
                "function with docstring": "def name(arg):\\n    \\"\\"\\"What it does.\\"\\"\\"\\n    return arg\\n",
                "list comprehension": "result = [x * 2 for x in items if x > 0]\\n",
                "dict counter": "counts = {}\\nfor w in words:\\n    counts[w] = counts.get(w, 0) + 1\\n",
                "menu loop": "while True:\\n    print(\\"1) Option\\\\n0) Exit\\")\\n    choice = input(\\"> \\")\\n    if choice == \\"0\\":\\n        break\\n    elif choice == \\"1\\":\\n        print(\\"Option 1\\")\\n"
            };
            var names = Object.keys(s);
            idle.commands.registerCommand("pySnippets.insert", "Python Snippets: Insert Snippet", function () {
                idle.window.showQuickPick(names, "Pick a snippet", function (i) { if (i !== null) idle.editor.insertText(s[names[i]]); });
            });
        }
        """,
        """
        // @name Emoji Picker
        // @id idle.emoji
        // @description Insert emoji in strings and comments from a quick list. 🎉
        // @author Idle Pro
        // @version 1.0.0
        // @icon face.smiling
        // @color #CCA700
        function activate(idle) {
            var list = "😀 grinning|😂 joy|😍 heart eyes|🤔 thinking|😎 cool|😭 crying|👍 thumbs up|👏 clap|🙏 pray|🔥 fire|✨ sparkles|🎉 party|❤️ heart|✅ check|❌ cross|⚠️ warning|💡 idea|🐛 bug|🚀 rocket|📦 package|📝 memo|🔧 wrench|⭐ star|🐍 snake|💻 laptop|📊 chart|⏰ alarm|🎯 target|🧪 test|🔒 lock".split("|");
            idle.commands.registerCommand("emoji.insert", "Emoji: Insert Emoji", function () {
                idle.window.showQuickPick(list, "Pick an emoji", function (i) { if (i !== null) idle.editor.insertText(list[i].split(" ")[0]); });
            });
        }
        """,
        """
        // @name Lorem Ipsum
        // @id idle.lorem
        // @description Placeholder text for your pages and tests: a sentence, a paragraph or a list.
        // @author Idle Pro
        // @version 1.0.0
        // @icon text.alignleft
        // @color #6D8086
        // @setting paragraphs number = 1 | Paragraphs to insert
        function activate(idle) {
            var w = "lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor incididunt ut labore et dolore magna aliqua enim ad minim veniam quis nostrud exercitation ullamco laboris nisi aliquip ex ea commodo consequat".split(" ");
            function sentence() {
                var n = 8 + Math.floor(Math.random() * 8), out = [];
                for (var i = 0; i < n; i++) out.push(w[Math.floor(Math.random() * w.length)]);
                var s = out.join(" ");
                return s[0].toUpperCase() + s.slice(1) + ".";
            }
            function paragraph() { var p = []; for (var i = 0; i < 5; i++) p.push(sentence()); return p.join(" "); }
            idle.commands.registerCommand("lorem.paragraph", "Lorem Ipsum: Insert Paragraphs", function () {
                var n = Math.max(1, Math.round(idle.config.get("paragraphs"))), p = [];
                for (var i = 0; i < n; i++) p.push(paragraph());
                idle.editor.insertText(p.join("\\n\\n"));
            });
            idle.commands.registerCommand("lorem.sentence", "Lorem Ipsum: Insert Sentence", function () { idle.editor.insertText(sentence()); });
        }
        """,
        """
        // @name Insert Date, Time & UUID
        // @id idle.insert-tools
        // @description Commands that write today's date, the time, a timestamp, a UUID or a random number at the cursor.
        // @author Idle Pro
        // @version 1.0.0
        // @icon calendar.badge.plus
        // @color #4FA3F7
        // @setting format choice:2026-12-31,31/12/2026,12/31/2026 = 2026-12-31 | Date format
        function activate(idle) {
            function pad(n) { return (n < 10 ? "0" : "") + n; }
            function date() {
                var d = new Date(), y = d.getFullYear(), m = pad(d.getMonth() + 1), dd = pad(d.getDate()), f = idle.config.get("format");
                if (f === "31/12/2026") return dd + "/" + m + "/" + y;
                if (f === "12/31/2026") return m + "/" + dd + "/" + y;
                return y + "-" + m + "-" + dd;
            }
            function time() { var d = new Date(); return pad(d.getHours()) + ":" + pad(d.getMinutes()); }
            function uuid() {
                return "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, function (c) {
                    var r = Math.random() * 16 | 0; return (c === "x" ? r : (r & 3 | 8)).toString(16);
                });
            }
            idle.commands.registerCommand("insert.date", "Insert: Date", function () { idle.editor.insertText(date()); });
            idle.commands.registerCommand("insert.time", "Insert: Time", function () { idle.editor.insertText(time()); });
            idle.commands.registerCommand("insert.datetime", "Insert: Date and Time", function () { idle.editor.insertText(date() + " " + time()); });
            idle.commands.registerCommand("insert.timestamp", "Insert: Unix Timestamp", function () { idle.editor.insertText(String(Math.floor(Date.now() / 1000))); });
            idle.commands.registerCommand("insert.uuid", "Insert: UUID", function () { idle.editor.insertText(uuid()); });
            idle.commands.registerCommand("insert.random", "Insert: Random Number…", function () {
                idle.window.showInputBox("Random number from 1 to…", "100", function (v) {
                    var max = parseInt(v, 10); if (max > 0) idle.editor.insertText(String(1 + Math.floor(Math.random() * max)));
                });
            });
        }
        """,
        """
        // @name PEP 8 Helper
        // @id idle.pep8
        // @description Gentle style hints for Python: long lines, tabs, missing spaces after commas, == None, camelCase names.
        // @author Idle Pro
        // @version 1.0.0
        // @icon checkmark.seal
        // @color #3572A5
        // @setting maxLength number = 79 | Max line length
        function activate(idle) {
            function check(file) {
                if (!file || idle.editor.getLanguage() !== "python") return;
                var max = idle.config.get("maxLength"), out = [];
                idle.editor.getText().split("\\n").forEach(function (l, i) {
                    var code = l.replace(/#.*$/, ""), msg = "";
                    if (l.length > max) msg = "line too long (" + l.length + " > " + max + ")";
                    else if (/^\\t/.test(l)) msg = "use 4 spaces, not tabs";
                    else if (/[=!]=\\s*None\\b/.test(code)) msg = "use 'is None' / 'is not None'";
                    else if (/,[^\\s\\n)\\]}'"]/.test(code) && !/["']/.test(code)) msg = "space after ','";
                    else if (/^\\s*def\\s+[a-z]+[A-Z]\\w*\\s*\\(/.test(l)) msg = "function names in snake_case";
                    else if (/^\\s*class\\s+[a-z]/.test(l)) msg = "class names in PascalCase";
                    else if (/^\\s*import\\s+\\w+\\s*,/.test(l)) msg = "one import per line";
                    if (msg) out.push({ line: i + 1, text: "PEP 8: " + msg, color: "#CCA700" });
                });
                idle.editor.setDecorations(file, out);
            }
            idle.onDidChangeText(check);
            idle.onDidChangeActiveEditor(check);
            idle.config.onDidChange(function () { check(idle.editor.getFileName()); });
        }
        """,
        """
        // @name JSON Tools
        // @id idle.json-tools
        // @description Format, minify and validate JSON (the file or the selection); errors appear on their line.
        // @author Idle Pro
        // @version 1.0.0
        // @icon curlybraces.square
        // @color #CBCB41
        // @setting indent choice:2,4,tab = 2 | Indentation
        function activate(idle) {
            function apply(fn) {
                var sel = idle.editor.getSelection(), text = sel || idle.editor.getText();
                try {
                    var out = fn(JSON.parse(text));
                    if (sel) idle.editor.replaceSelection(out); else idle.editor.setText(out);
                } catch (e) { idle.window.showInformationMessage("Invalid JSON: " + e.message); }
            }
            function indent() { var v = idle.config.get("indent"); return v === "tab" ? "\\t" : parseInt(v, 10); }
            idle.commands.registerCommand("json.format", "JSON: Format", function () { apply(function (o) { return JSON.stringify(o, null, indent()); }); });
            idle.commands.registerCommand("json.minify", "JSON: Minify", function () { apply(function (o) { return JSON.stringify(o); }); });
            idle.commands.registerCommand("json.sortKeys", "JSON: Sort Keys", function () {
                function sort(o) {
                    if (Array.isArray(o)) return o.map(sort);
                    if (o && typeof o === "object") { var r = {}; Object.keys(o).sort().forEach(function (k) { r[k] = sort(o[k]); }); return r; }
                    return o;
                }
                apply(function (o) { return JSON.stringify(sort(o), null, indent()); });
            });
            idle.onDidChangeText(function (file) {
                if (idle.editor.getLanguage() !== "json") return;
                var t = idle.editor.getText();
                try { if (t.trim()) JSON.parse(t); idle.editor.setDecorations(file, []); }
                catch (e) {
                    var m = String(e.message).match(/position (\\d+)/), line = 1;
                    if (m) line = t.slice(0, parseInt(m[1], 10)).split("\\n").length;
                    idle.editor.setDecorations(file, [{ line: line, text: "✗ " + e.message, color: "#F14C4C" }]);
                }
            });
        }
        """,
        """
        // @name Code Spell Checker
        // @id idle.spell
        // @description Finds spelling mistakes in comments and strings (camelCase and snake_case are split), with the iOS dictionary.
        // @author Idle Pro
        // @version 1.1.0
        // @icon textformat.abc.dottedunderline
        // @color #4FA3F7
        // @setting language choice:auto,en,it,es,fr,de = auto | Dictionary (auto: English and the languages of the iPad)
        // @setting ignore text = def,elif,args,kwargs,str,int,len,init,repr,src,img,const,async,js,py,np,pd | Words to ignore (comma separated)
        function activate(idle) {
            function check(file) {
                if (!file) return;
                var ignore = {};
                idle.config.get("ignore").split(",").forEach(function (w) { ignore[w.trim().toLowerCase()] = 1; });
                var out = [];
                idle.editor.getText().split("\\n").forEach(function (line, i) {
                    if (out.length > 60) return;
                    var parts = (line.match(/(#|\\/\\/).*$/) || [""])[0] + " " + (line.match(/(["'])(?:(?!\\1).)*\\1/g) || []).join(" ");
                    var words = parts.replace(/([a-z])([A-Z])/g, "$1 $2").replace(/[^A-Za-zÀ-ÿ']+/g, " ").split(" ")
                        .filter(function (w) { return w.length > 3 && !ignore[w.toLowerCase()]; });
                    if (!words.length) return;
                    var bad = idle.text.misspelled(words.join(" "), idle.config.get("language"));
                    if (bad.length) out.push({ line: i + 1, text: "spelling: " + bad.slice(0, 3).join(", "), color: "#4FA3F7" });
                });
                idle.editor.setDecorations(file, out);
            }
            idle.onDidSave(check);
            idle.onDidChangeActiveEditor(check);
            idle.config.onDidChange(function () { check(idle.editor.getFileName()); });
        }
        """,
        """
        // @name Indent Rainbow Checker
        // @id idle.indent
        // @description Marks the lines whose indentation isn't a multiple of 4 spaces, or mixes tabs and spaces.
        // @author Idle Pro
        // @version 1.0.0
        // @icon increase.indent
        // @color #B180D7
        // @setting size number = 4 | Spaces per level
        function activate(idle) {
            function check(file) {
                if (!file) return;
                var size = Math.max(1, idle.config.get("size")), out = [];
                idle.editor.getText().split("\\n").forEach(function (l, i) {
                    if (!l.trim()) return;
                    var lead = l.match(/^[ \\t]*/)[0];
                    if (lead.indexOf("\\t") >= 0 && lead.indexOf(" ") >= 0) out.push({ line: i + 1, text: "tabs and spaces mixed", color: "#F14C4C" });
                    else if (lead.indexOf("\\t") < 0 && lead.length % size) out.push({ line: i + 1, text: lead.length + " spaces (not a multiple of " + size + ")", color: "#B180D7" });
                });
                idle.editor.setDecorations(file, out);
            }
            idle.onDidChangeText(check);
            idle.onDidChangeActiveEditor(check);
        }
        """,
        """
        // @name Auto Run
        // @id idle.auto-run
        // @description Runs the file by itself when you stop typing (or when you save). Tap the status bar item to turn it on or off.
        // @author Idle Pro
        // @version 1.0.0
        // @icon play.circle
        // @color #89D185
        // @setting when choice:pause,save = save | Run after a typing pause or after saving
        // @setting delay number = 1.5 | Seconds of pause before running
        function activate(idle) {
            var on = idle.storage.get("on") === "1", timer = 0;
            function show() { idle.window.setStatusBarItem("ar", on ? "▶ Auto" : "▷ Auto", on ? "Auto Run is on" : "Auto Run is off", "autoRun.toggle"); }
            idle.commands.registerCommand("autoRun.toggle", "Auto Run: Toggle", function () { on = !on; idle.storage.set("on", on ? "1" : ""); show(); });
            idle.onDidChangeText(function () {
                if (!on || idle.config.get("when") !== "pause") return;
                if (timer) clearTimeout(timer);
                timer = setTimeout(function () { idle.commands.executeCommand("idle.run"); }, Math.max(0.5, idle.config.get("delay")) * 1000);
            });
            idle.onDidSave(function (f) { if (on && idle.config.get("when") === "save" && f === idle.editor.getFileName()) idle.commands.executeCommand("idle.run"); });
            show();
        }
        """,
        """
        // @name Typing Speed
        // @id idle.wpm
        // @description Your typing speed (words per minute) live in the status bar, and your record of the day.
        // @author Idle Pro
        // @version 1.0.0
        // @icon speedometer
        // @color #F48771
        function activate(idle) {
            var keys = [];
            var best = parseInt(idle.storage.get("best") || "0", 10);
            idle.onDidType(function () { keys.push(Date.now()); });
            setInterval(function () {
                var now = Date.now();
                keys = keys.filter(function (t) { return now - t < 60000; });
                var recent = keys.filter(function (t) { return now - t < 10000; }).length;
                var wpm = Math.round(recent * 6 / 5);
                if (wpm > best) { best = wpm; idle.storage.set("best", String(best)); }
                idle.window.setStatusBarItem("wpm", "⌨ " + wpm + " wpm", "Record: " + best + " wpm", "");
            }, 2000);
        }
        """,
        """
        // @name Clock
        // @id idle.clock
        // @description The time in the status bar (useful in full screen), with an optional alarm.
        // @author Idle Pro
        // @version 1.0.0
        // @icon clock.fill
        // @color #6D8086
        // @setting seconds bool = false | Show the seconds
        // @setting alarm text =  | Alarm at (HH:MM), empty = none
        function activate(idle) {
            var rang = "";
            function pad(n) { return (n < 10 ? "0" : "") + n; }
            function tick() {
                var d = new Date(), hm = pad(d.getHours()) + ":" + pad(d.getMinutes());
                idle.window.setStatusBarItem("clock", "🕒 " + hm + (idle.config.get("seconds") ? ":" + pad(d.getSeconds()) : ""), d.toDateString(), "");
                if (idle.config.get("alarm") === hm && rang !== hm) {
                    rang = hm;
                    idle.audio.play("alert");
                    idle.window.showInformationMessage("⏰ It's " + hm + "!");
                }
            }
            setInterval(tick, 1000);
            tick();
        }
        """,
        """
        // @name Code Stats
        // @id idle.code-stats
        // @description Statistics of the folder: files, lines of code, comments, blank lines, functions and classes, per language.
        // @author Idle Pro
        // @version 1.0.0
        // @icon chart.bar.xaxis
        // @color #519ABA
        function activate(idle) {
            idle.commands.registerCommand("codeStats.show", "Code Stats: Show Statistics", function () {
                var langs = {}, total = { code: 0, comments: 0, blank: 0, defs: 0, classes: 0 };
                idle.workspace.files().forEach(function (f) {
                    var ext = (f.match(/\\.(\\w+)$/) || [, "other"])[1];
                    if (/^(png|jpg|jpeg|gif|pdf|mp3|wav|zip)$/i.test(ext)) return;
                    var l = langs[ext] = langs[ext] || { files: 0, lines: 0 };
                    l.files += 1;
                    idle.workspace.read(f).split("\\n").forEach(function (line) {
                        var t = line.trim();
                        l.lines += 1;
                        if (!t) total.blank++;
                        else if (/^(#|\\/\\/|--)/.test(t)) total.comments++;
                        else { total.code++; if (/^(def|function)\\s/.test(t)) total.defs++; if (/^class\\s/.test(t)) total.classes++; }
                    });
                });
                var rows = Object.keys(langs).sort(function (a, b) { return langs[b].lines - langs[a].lines; })
                    .map(function (k) { return "." + k + ": " + langs[k].files + " files, " + langs[k].lines + " lines"; });
                rows.unshift("Code " + total.code + " · Comments " + total.comments + " · Blank " + total.blank + " · Functions " + total.defs + " · Classes " + total.classes);
                idle.window.showQuickPick(rows, "Statistics of " + idle.workspace.name(), function () {});
            });
        }
        """,
        """
        // @name Last Edited
        // @id idle.last-edited
        // @description Shows next to the cursor line when you last changed it (kept per file while the app is open). A tiny "blame" for you.
        // @author Idle Pro
        // @version 1.0.0
        // @icon clock.arrow.circlepath
        // @color #808080
        function activate(idle) {
            var stamps = {}, prev = {};
            function ago(t) {
                var s = Math.floor((Date.now() - t) / 1000);
                if (s < 60) return "just now";
                if (s < 3600) return Math.floor(s / 60) + " min ago";
                return Math.floor(s / 3600) + " h ago";
            }
            idle.onDidChangeText(function (file) {
                var lines = idle.editor.getText().split("\\n"), old = prev[file] || [], st = stamps[file] = stamps[file] || {};
                lines.forEach(function (l, i) { if (old[i] !== l && old.length) st[i + 1] = Date.now(); });
                prev[file] = lines;
                var cur = idle.editor.getCursorLine();
                idle.editor.setDecorations(file, st[cur] ? [{ line: cur, text: "you, " + ago(st[cur]), color: "#808080" }] : []);
            });
            idle.onDidChangeActiveEditor(function (f) { if (f) prev[f] = idle.editor.getText().split("\\n"); });
        }
        """,
        """
        // @name Read Aloud
        // @id idle.read-aloud
        // @description Reads the selection (or the output errors) aloud with the iOS voice. Great to proofread comments and texts.
        // @author Idle Pro
        // @version 1.0.0
        // @icon speaker.wave.3
        // @color #C586C0
        // @setting voice choice:en-US,en-GB,it-IT,es-ES,fr-FR,de-DE = en-US | Voice
        // @setting errors bool = false | Read the errors aloud
        function activate(idle) {
            idle.commands.registerCommand("readAloud.selection", "Read Aloud: Read Selection", function () {
                var t = idle.editor.getSelection() || idle.editor.getText().split("\\n")[idle.editor.getCursorLine() - 1];
                if (t) idle.audio.speak(t, idle.config.get("voice"));
            });
            idle.onDidRunFinish(function (run) {
                if (!run.success && idle.config.get("errors")) idle.audio.speak("Line " + run.line + ". " + run.error, idle.config.get("voice"));
            });
        }
        """,
        """
        // @name Run Streak
        // @id idle.run-streak
        // @description Counts your runs and errors of today, with your best streak of runs without errors.
        // @author Idle Pro
        // @version 1.0.0
        // @icon flame
        // @color #F14C4C
        function activate(idle) {
            var today = new Date().toDateString();
            if (idle.storage.get("day") !== today) { idle.storage.set("day", today); idle.storage.set("s", "{}"); }
            var s; try { s = JSON.parse(idle.storage.get("s") || "{}"); } catch (e) { s = {}; }
            s.runs = s.runs || 0; s.errors = s.errors || 0; s.streak = s.streak || 0; s.best = s.best || 0;
            function show() {
                idle.window.setStatusBarItem("streak", "🔥 " + s.streak, "Today: " + s.runs + " runs, " + s.errors + " errors · best streak " + s.best, "");
            }
            idle.onDidRunFinish(function (run) {
                s.runs++;
                if (run.success) { s.streak++; if (s.streak > s.best) s.best = s.streak; } else { s.errors++; s.streak = 0; }
                idle.storage.set("s", JSON.stringify(s));
                show();
            });
            show();
        }
        """,
        """
        // @name Quick Notes
        // @id idle.quick-notes
        // @description Jot a note without leaving the code: they're kept in NOTES.md of the folder, with the date.
        // @author Idle Pro
        // @version 1.0.0
        // @icon note.text
        // @color #E2C08D
        function activate(idle) {
            idle.commands.registerCommand("notes.add", "Quick Notes: Add Note…", function () {
                idle.window.showInputBox("Note", "", function (text) {
                    if (!text) return;
                    var back = idle.editor.getFileName(), line = idle.editor.getCursorLine();
                    idle.editor.open("NOTES.md", 1);
                    var old = idle.editor.getText();
                    idle.editor.setText((old ? old.replace(/\\n*$/, "\\n") : "# Notes\\n\\n") + "- " + new Date().toLocaleString() + " — " + text + (back ? " (" + back + ":" + line + ")" : "") + "\\n");
                    idle.commands.executeCommand("idle.save");
                    if (back) idle.editor.open(back, line);
                    idle.window.showInformationMessage("Note saved in NOTES.md");
                });
            });
            idle.commands.registerCommand("notes.open", "Quick Notes: Open Notes", function () { idle.editor.open("NOTES.md", 1); });
        }
        """,
        """
        // @name Color Info
        // @id idle.color-info
        // @description Next to a line with a color (#hex, rgb(), hsl()) shows its other formats; a command converts the selected color.
        // @author Idle Pro
        // @version 1.0.0
        // @icon paintpalette
        // @color #E06C75
        function activate(idle) {
            function hexToRgb(h) {
                h = h.replace("#", ""); if (h.length === 3) h = h.split("").map(function (c) { return c + c; }).join("");
                var n = parseInt(h.slice(0, 6), 16); return [n >> 16 & 255, n >> 8 & 255, n & 255];
            }
            function rgbToHsl(r, g, b) {
                r /= 255; g /= 255; b /= 255;
                var max = Math.max(r, g, b), min = Math.min(r, g, b), h = 0, s = 0, l = (max + min) / 2, d = max - min;
                if (d) { s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
                    h = max === r ? (g - b) / d + (g < b ? 6 : 0) : max === g ? (b - r) / d + 2 : (r - g) / d + 4; h *= 60; }
                return [Math.round(h), Math.round(s * 100), Math.round(l * 100)];
            }
            function paint(file) {
                if (!file) return;
                var out = [];
                idle.editor.getText().split("\\n").forEach(function (l, i) {
                    var m = l.match(/#([0-9a-fA-F]{6}|[0-9a-fA-F]{3})\\b/);
                    if (!m) return;
                    var c = hexToRgb(m[0]), hsl = rgbToHsl(c[0], c[1], c[2]);
                    out.push({ line: i + 1, text: "■ rgb(" + c.join(", ") + ")  hsl(" + hsl[0] + ", " + hsl[1] + "%, " + hsl[2] + "%)", color: "#" + c.map(function (x) { return (x < 16 ? "0" : "") + x.toString(16); }).join("") });
                });
                idle.editor.setDecorations(file, out.slice(0, 80));
            }
            idle.onDidChangeText(paint);
            idle.onDidChangeActiveEditor(paint);
        }
        """,
        """
        // @name Zen of Python
        // @id idle.zen
        // @description A line of the Zen of Python (import this) each time you open the app, and on demand.
        // @author Idle Pro
        // @version 1.0.0
        // @icon leaf
        // @color #89D185
        function activate(idle) {
            var zen = ["Beautiful is better than ugly.", "Explicit is better than implicit.", "Simple is better than complex.",
                "Complex is better than complicated.", "Flat is better than nested.", "Sparse is better than dense.", "Readability counts.",
                "Errors should never pass silently.", "In the face of ambiguity, refuse the temptation to guess.",
                "There should be one-- and preferably only one --obvious way to do it.", "Now is better than never.",
                "If the implementation is hard to explain, it's a bad idea.", "If the implementation is easy to explain, it may be a good idea."];
            function one() { idle.window.showInformationMessage("🐍 " + zen[Math.floor(Math.random() * zen.length)]); }
            idle.commands.registerCommand("zen.show", "Zen of Python: Show a Line", one);
            setTimeout(one, 3000);
        }
        """,
        """
        // @name Regex Tester
        // @id idle.regex
        // @description Type a regular expression and see which lines of the file match it, then jump to them.
        // @author Idle Pro
        // @version 1.0.0
        // @icon magnifyingglass.circle
        // @color #D16969
        function activate(idle) {
            idle.commands.registerCommand("regex.test", "Regex: Test on File…", function () {
                idle.window.showInputBox("Regular expression (JavaScript syntax)", idle.storage.get("last"), function (pat) {
                    if (!pat) return;
                    idle.storage.set("last", pat);
                    var re; try { re = new RegExp(pat); } catch (e) { idle.window.showInformationMessage("Invalid regex: " + e.message); return; }
                    var hits = [], file = idle.editor.getFileName();
                    idle.editor.getText().split("\\n").forEach(function (l, i) { var m = l.match(re); if (m) hits.push({ line: i + 1, text: m[0] }); });
                    idle.editor.setDecorations(file, hits.map(function (h) { return { line: h.line, text: "≈ " + h.text, color: "#D16969" }; }));
                    if (!hits.length) { idle.window.showInformationMessage("No match."); return; }
                    idle.window.showQuickPick(hits.map(function (h) { return h.line + ": " + h.text; }), hits.length + " matches",
                        function (i) { if (i !== null) idle.editor.goToLine(hits[i].line); });
                });
            });
            idle.commands.registerCommand("regex.clear", "Regex: Clear Highlights", function () { idle.editor.setDecorations(idle.editor.getFileName(), []); });
        }
        """,
        """
        // @name Break Reminder
        // @id idle.break-reminder
        // @description Reminds you to look away from the screen and stretch (the 20-20-20 rule for your eyes).
        // @author Idle Pro
        // @version 1.0.0
        // @icon eye
        // @color #4FA3F7
        // @setting every number = 20 | Minutes between reminders
        // @setting sound bool = true | Play a chime
        function activate(idle) {
            var tips = ["Look at something 6 meters away for 20 seconds 👀", "Stand up and stretch 🧘", "Drink some water 💧", "Relax your shoulders 😌"];
            var last = Date.now();
            setInterval(function () {
                if (Date.now() - last < Math.max(1, idle.config.get("every")) * 60000) return;
                last = Date.now();
                if (idle.config.get("sound")) idle.audio.play("chime");
                idle.window.showInformationMessage(tips[Math.floor(Math.random() * tips.length)]);
            }, 15000);
        }
        """,
        """
        // @name Flashcards
        // @id idle.flashcards
        // @description Study with flashcards written in your files: a line "# Q: question" followed by "# A: answer" (in .py, .md or .txt files). Flashcards: Study asks them in random order and keeps your score.
        // @author Idle Pro
        // @version 1.0.0
        // @icon rectangle.on.rectangle.angled
        // @color #C586C0
        // @setting scope choice:folder,file = folder | Where the cards come from: the whole folder or the open file
        function activate(idle) {
            function cardsIn(text, file) {
                var out = [], lines = text.split("\\n");
                for (var i = 0; i < lines.length; i++) {
                    var q = lines[i].match(/^\\s*(?:#|\\/\\/|>)?\\s*Q:\\s*(.+)$/i);
                    if (!q) continue;
                    for (var j = i + 1; j < Math.min(lines.length, i + 6); j++) {
                        var a = lines[j].match(/^\\s*(?:#|\\/\\/|>)?\\s*A:\\s*(.+)$/i);
                        if (a) { out.push({ q: q[1].trim(), a: a[1].trim(), file: file, line: i + 1 }); break; }
                    }
                }
                return out;
            }
            function allCards() {
                if (idle.config.get("scope") === "file") return cardsIn(idle.editor.getText(), idle.editor.getFileName());
                var out = [], files = idle.workspace.files();
                for (var i = 0; i < files.length; i++) {
                    if (!/\\.(py|md|txt)$/i.test(files[i])) continue;
                    out = out.concat(cardsIn(idle.workspace.read(files[i]) || "", files[i]));
                }
                return out;
            }
            function score() {
                var s = (idle.storage.get("score") || "0/0").split("/");
                return { ok: parseInt(s[0]) || 0, all: parseInt(s[1]) || 0 };
            }
            function save(sc) { idle.storage.set("score", sc.ok + "/" + sc.all); }
            function show() {
                var sc = score();
                idle.window.setStatusBarItem("fc", "🃏 " + sc.ok + "/" + sc.all, "Flashcards: study", "flashcards.study");
            }
            function ask(deck, n) {
                if (!deck.length) { idle.window.showInformationMessage("Round over! Score: " + score().ok + "/" + score().all); return; }
                var c = deck.shift();
                idle.window.showQuickPick(["Show the answer", "Skip", "Stop"], "Q" + n + ": " + c.q, function (i) {
                    if (i === 0) {
                        idle.window.showQuickPick(["I knew it ✓", "I didn't know it ✗", "Stop"], "A: " + c.a, function (k) {
                            if (k === 0 || k === 1) {
                                var sc = score(); sc.all += 1; if (k === 0) sc.ok += 1; save(sc); show();
                                if (k === 1) deck.push(c);
                                ask(deck, n + 1);
                            }
                        });
                    } else if (i === 1) { ask(deck, n + 1); }
                });
            }
            idle.commands.registerCommand("flashcards.study", "Flashcards: Study", function () {
                var deck = allCards();
                if (!deck.length) { idle.window.showInformationMessage("No flashcards yet: write a line \\"# Q: …\\" and under it \\"# A: …\\"."); return; }
                for (var i = deck.length - 1; i > 0; i--) { var j = Math.floor(Math.random() * (i + 1)); var t = deck[i]; deck[i] = deck[j]; deck[j] = t; }
                ask(deck, 1);
            });
            idle.commands.registerCommand("flashcards.reset", "Flashcards: Reset the Score", function () { save({ ok: 0, all: 0 }); show(); });
            show();
        }
        """,
        """
        // @name Complexity
        // @id idle.complexity
        // @description Next to every function, a rough estimate of how its time grows with the size of the input: O(1), O(n), O(n²)… from its nested loops (and "recursive" when it calls itself). A hint for studying, not a proof.
        // @author Idle Pro
        // @version 1.0.0
        // @icon chart.line.uptrend.xyaxis
        // @color #4EC9B0
        // @setting show bool = true | Show the estimate next to the functions
        function activate(idle) {
            var sup = ["", "", "²", "³", "⁴", "⁵"];
            function indent(l) { var m = l.match(/^[ \\t]*/)[0]; return m.replace(/\\t/g, "    ").length; }
            function analyse(text) {
                var lines = text.split("\\n"), out = [];
                for (var i = 0; i < lines.length; i++) {
                    var d = lines[i].match(/^(\\s*)(?:async\\s+)?def\\s+([A-Za-z_]\\w*)/);
                    if (!d) continue;
                    var base = indent(lines[i]), name = d[2], stack = [], depth = 0, rec = false, halves = false;
                    for (var j = i + 1; j < lines.length; j++) {
                        var l = lines[j];
                        if (!l.trim() || /^\\s*#/.test(l)) continue;
                        var ind = indent(l);
                        if (ind <= base) break;
                        while (stack.length && ind <= stack[stack.length - 1]) stack.pop();
                        if (/^\\s*(for|while)\\b/.test(l)) {
                            stack.push(ind);
                            if (stack.length > depth) depth = stack.length;
                            if (/\\/\\/=?\\s*2|>>=?\\s*1|\\*=\\s*2/.test(lines.slice(j, j + 8).join("\\n"))) halves = true;
                        }
                        if (/\\[[^\\]]*\\bfor\\b[^\\]]*\\bfor\\b/.test(l)) depth = Math.max(depth, stack.length + 2);
                        else if (/\\[[^\\]]*\\bfor\\b/.test(l)) depth = Math.max(depth, stack.length + 1);
                        if (new RegExp("\\\\b" + name + "\\\\s*\\\\(").test(l) && !/^\\s*def\\b/.test(l)) rec = true;
                    }
                    var est = depth === 0 ? "O(1)" : (depth === 1 ? (halves ? "O(log n)" : "O(n)") : "O(n" + (sup[depth] || "^" + depth) + ")");
                    out.push({ line: i + 1, text: "⏱ " + est + (rec ? " · recursive" : ""), color: depth >= 3 ? "#F14C4C" : (depth === 2 ? "#CCA700" : "#4EC9B0") });
                }
                return out;
            }
            function update() {
                var f = idle.editor.getFileName();
                if (!/\\.py$/.test(f)) return;
                idle.editor.setDecorations(f, idle.config.get("show") ? analyse(idle.editor.getText()) : []);
            }
            var t = 0;
            idle.onDidChangeText(function () { clearTimeout(t); t = setTimeout(update, 700); });
            idle.onDidChangeActiveEditor(update);
            idle.config.onDidChange(update);
            update();
        }
        """,
        """
        // @name Course Snippets
        // @id idle.snippets
        // @description Your recurring pieces of code, one tap away: reading a file, a menu with while, safe input of a number, counting with a dictionary… Save your own from the selection.
        // @author Idle Pro
        // @version 1.0.0
        // @icon text.badge.plus
        // @color #DCDCAA
        function activate(idle) {
            var builtIn = [
                ["Read a file line by line", "with open(\\"input.txt\\", encoding=\\"utf-8\\") as f:\\n    for riga in f:\\n        riga = riga.strip()\\n        print(riga)\\n"],
                ["Write a file", "with open(\\"output.txt\\", \\"w\\", encoding=\\"utf-8\\") as f:\\n    f.write(\\"testo\\\\n\\")\\n"],
                ["Menu with while", "while True:\\n    print(\\"1) Opzione uno\\")\\n    print(\\"2) Opzione due\\")\\n    print(\\"0) Esci\\")\\n    scelta = input(\\"Scelta: \\")\\n    if scelta == \\"1\\":\\n        pass\\n    elif scelta == \\"2\\":\\n        pass\\n    elif scelta == \\"0\\":\\n        break\\n    else:\\n        print(\\"Scelta non valida\\")\\n"],
                ["Safe input of an integer", "while True:\\n    try:\\n        n = int(input(\\"Numero: \\"))\\n        break\\n    except ValueError:\\n        print(\\"Non è un numero intero, riprova.\\")\\n"],
                ["Count with a dictionary", "conteggi = {}\\nfor x in dati:\\n    conteggi[x] = conteggi.get(x, 0) + 1\\n"],
                ["Main function", "def main():\\n    pass\\n\\n\\nif __name__ == \\"__main__\\":\\n    main()\\n"],
                ["Class", "class Nome:\\n    def __init__(self, valore):\\n        self.valore = valore\\n\\n    def __repr__(self):\\n        return f\\"Nome({self.valore!r})\\"\\n"],
                ["List comprehension with if", "risultato = [x for x in lista if x > 0]\\n"]
            ];
            function mine() { try { return JSON.parse(idle.storage.get("mine") || "[]"); } catch (e) { return []; } }
            function all() { return mine().concat(builtIn); }
            idle.commands.registerCommand("snippets.insert", "Snippets: Insert…", function () {
                var list = all();
                idle.window.showQuickPick(list.map(function (s) { return s[0]; }), "Insert a snippet", function (i) {
                    if (i !== null && i !== undefined && list[i]) idle.editor.insertText(list[i][1]);
                });
            });
            idle.commands.registerCommand("snippets.save", "Snippets: Save the Selection as a Snippet", function () {
                var sel = idle.editor.getSelection();
                if (!sel) { idle.window.showInformationMessage("Select some code first."); return; }
                idle.window.showInputBox("Name of the snippet", "", function (name) {
                    if (!name) return;
                    var m = mine(); m.unshift([name, sel]); idle.storage.set("mine", JSON.stringify(m));
                    idle.window.showInformationMessage("Saved \\"" + name + "\\": find it in Snippets: Insert…");
                });
            });
            idle.commands.registerCommand("snippets.delete", "Snippets: Delete One of Mine…", function () {
                var m = mine();
                if (!m.length) { idle.window.showInformationMessage("You have no snippets of your own yet."); return; }
                idle.window.showQuickPick(m.map(function (s) { return s[0]; }), "Delete which?", function (i) {
                    if (i === null || i === undefined) return;
                    m.splice(i, 1); idle.storage.set("mine", JSON.stringify(m));
                });
            });
            idle.window.setStatusBarItem("sn", "{ } Snippets", "Insert a snippet", "snippets.insert");
        }
        """,
        """
        // @name Exam Timer
        // @id idle.exam-timer
        // @description Practice like at the exam: a countdown in the status bar, a warning 10 and 1 minutes before the end, and a sound when time is up. Tap it to start or stop.
        // @author Idle Pro
        // @version 1.0.0
        // @icon hourglass
        // @color #CE9178
        // @setting minutes number = 120 | Length of the exam (minutes)
        // @setting warn number = 10 | First warning (minutes before the end)
        function activate(idle) {
            var left = 0, timer = 0, warned = false, last = false;
            function fmt(s) {
                var h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), x = s % 60;
                return (h ? h + ":" + (m < 10 ? "0" : "") : "") + m + ":" + (x < 10 ? "0" : "") + x;
            }
            function show() {
                if (!timer) { idle.window.setStatusBarItem("ex", "📝 Exam", "Start the exam timer", "exam.toggle"); return; }
                idle.window.setStatusBarItem("ex", (left <= 60 ? "⏰ " : "📝 ") + fmt(left), "Tap to stop", "exam.toggle");
            }
            function tick() {
                left -= 1;
                var w = Math.max(1, Math.round(idle.config.get("warn"))) * 60;
                if (!warned && left <= w) { warned = true; idle.audio.play("alert"); idle.window.showInformationMessage(Math.round(w / 60) + " minutes left: check your code and save!"); }
                if (!last && left <= 60) { last = true; idle.audio.play("alert"); idle.window.showInformationMessage("1 minute left!"); }
                if (left <= 0) {
                    clearInterval(timer); timer = 0;
                    idle.audio.play("fanfare"); idle.haptic("warning");
                    idle.window.showInformationMessage("Time is up! Pens down 🖊️");
                }
                show();
            }
            idle.commands.registerCommand("exam.toggle", "Exam Timer: Start / Stop", function () {
                if (timer) { clearInterval(timer); timer = 0; }
                else { left = Math.max(1, Math.round(idle.config.get("minutes"))) * 60; warned = false; last = false; timer = setInterval(tick, 1000); }
                show();
            });
            show();
        }
        """,
    ]
}
