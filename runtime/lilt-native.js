({
  requires: [
    { "import-type": "builtin", name: "json" },
    { "import-type": "builtin", name: "filelib" },
    { "import-type": "builtin", name: "either" },
    { "import-type": "builtin", name: "system" }
  ],
  provides: {
    shorthands: {
      Either: { tag: "name", origin: { "import-type": "uri", uri: "builtin://either" }, name: "Either" }
    },
    values: {
      "attempt": ["forall", ["a"], ["arrow", [["arrow", [], ["tid", "a"]]],
        ["tyapp", "Either", [["tid", "a"], "Any"]]]],
      "parse-json": ["arrow", ["String"], {
        tag: "name",
        origin: { "import-type": "uri", uri: "builtin://json-structs" },
        name: "JSON"
      }],
      "regular-file": ["arrow", ["String"], "Boolean"],
      "quit": ["arrow", ["Number"], "tbot"],
      "json-quote": ["arrow", ["String"], "String"],
      "sha256-text": ["arrow", ["String"], "String"],
      "read-text": ["arrow", ["String"], "String"],
      "write-new-file": ["arrow", ["String", "String"], "String"]
    }
  },
  nativeRequires: ["fs", "path", "crypto"],
  theModule: function(runtime, namespace, uri, json, files, either, system, fs, path, crypto) {
    // Pyret 0.1.30's native declarations for these functions are Any.
    // Preserve their implementations and give the checker their actual types.
    const jsonValues = runtime.getField(json, "values");
    const fileValues = runtime.getField(files, "values");
    return runtime.makeModuleReturn({
      "attempt": runtime.makeFunction(runtime.execThunk, "attempt"),
      "quit": runtime.getField(runtime.getField(system, "values"), "exit-quiet"),
      "json-quote": runtime.makeFunction(function(value) {
        runtime.checkArity(1, arguments, false);
        runtime.checkString(value);
        return runtime.makeString(JSON.stringify(value));
      }, "json-quote"),
      "sha256-text": runtime.makeFunction(function(value) {
        runtime.checkArity(1, arguments, false);
        runtime.checkString(value);
        return runtime.makeString(crypto.createHash("sha256").update(runtime.unwrap(value), "utf8").digest("hex"));
      }, "sha256-text"),
      "parse-json": runtime.getField(jsonValues, "read-json"),
      "regular-file": runtime.getField(fileValues, "is-file"),
      "read-text": runtime.getField(fileValues, "file-to-string"),
      "write-new-file": runtime.makeFunction(function(filename, contents) {
        runtime.checkArity(2, arguments, false);
        runtime.checkString(filename);
        runtime.checkString(contents);
        const destination = runtime.unwrap(filename);
        let staging;
        try {
          // Complete the file beside its destination, then publish it without
          // a check-then-rename race. linkSync refuses any existing entry.
          staging = fs.mkdtempSync(path.join(path.dirname(destination), ".lilt-output-"));
          const payload = path.join(staging, "snapshot.json");
          fs.writeFileSync(payload, runtime.unwrap(contents), { flag: "wx", mode: 0o600 });
          fs.linkSync(payload, destination);
          return runtime.makeString("");
        } catch (error) {
          const reason = error.code === "EEXIST" ? "output already exists" : "cannot write output";
          return runtime.makeString(reason + ": " + destination +
            (error.code ? " (" + error.code + ")" : ""));
        } finally {
          if (staging) {
            // Never remove the destination, including after a successful link.
            try { fs.rmSync(staging, { recursive: true, force: true }); } catch (_) { /* best effort */ }
          }
        }
      }, "write-new-file")
    }, {});
  }
})
