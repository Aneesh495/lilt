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
      "read-text": ["arrow", ["String"], "String"]
    }
  },
  nativeRequires: [],
  theModule: function(runtime, namespace, uri, json, files, either, system) {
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
      "parse-json": runtime.getField(jsonValues, "read-json"),
      "regular-file": runtime.getField(fileValues, "is-file"),
      "read-text": runtime.getField(fileValues, "file-to-string")
    }, {});
  }
})
