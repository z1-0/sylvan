# Regression test for `lib/util.nix'.
#
# Run: nix eval --file tests/unique-by-path.nix
#
# uniqueByPath drops repeated module nodes by path, keeps the first occurrence
# and keeps tree order. The store-context case is the regression: the previous
# implementation keyed an attrset by `toString n.path', which forced the
# context off and failed with `is not allowed to refer to a store path'.

let
  inherit (builtins)
    hasContext
    head
    isString
    length
    toString
    ;

  uniqueByPath = (import ../lib/util.nix).uniqueByPath;

  check =
    name: ok:
    if ok then
      true
    else
      throw "uniqueByPath test failed: ${name}";

  # [ a b a ] -> [ a b ], first occurrence kept.
  repeated = uniqueByPath [
    { path = "a"; id = 1; }
    { path = "b"; id = 2; }
    { path = "a"; id = 3; }
  ];

  # `builtins.path' returns a string carrying store context on Nix 2.35; a
  # version that returns a path instead must work too.
  storePath = builtins.path {
    path = ./unique-by-path.nix;
    name = "unique-by-path-test";
  };

  # Handle both return types. On Nix 2.35 this is a string with store
  # context, which is the case the old attrset implementation forced off.
  storeText = if isString storePath then storePath else toString storePath;

  contextOk = if isString storePath then hasContext storeText else true;

  storeNodes = [
    { path = storePath; id = 1; }
    { path = storePath; id = 2; }
  ];

  storeUnique = uniqueByPath storeNodes;
in
if
  check "repeated path keeps first occurrence and order" (map (n: n.id) repeated == [ 1 2 ])
  && check "empty list stays empty" (uniqueByPath [ ] == [ ])
  && check "store path string carries a context" contextOk
  && check "duplicate store-context path is deduped" (
    length storeUnique == 1 && (head storeUnique).id == 1
  )
then
  "uniqueByPath tests passed"
else
  throw "uniqueByPath test failed"
