# Turns the README's `Every case in example/' table into `checks'.
#
# Each configuration is compared against the exact set of `META_*' variables it
# must carry, so a module that reaches too far fails as loudly as one that
# reaches too little. Run with `nix flake check' in `example/'.
{
  config,
  lib,
  ...
}:
let
  # `mac' is darwin and cannot be evaluated on a Linux machine, so it has no
  # expectation here; evaluate it on darwin to check it.
  expectations = {
    laptop = {
      system = "x86_64-linux";

      os = [
        # `shared/' reaches every host whatever `class' says, so the darwin one
        # lands here too: `class' adds, it never removes.
        "META_CLASS_DARWIN"
        "META_CLASS_NIXOS"
        "META_CN"
        "META_OS_USERS"
        "META_ROOT_CLASS"
        "META_ROOT_HOST"
        "META_SAME_CLASS"
        "META_SHARED_ADD_NIXOS"
        "META_TEST_NIXOS"
        "META_TEST_SHARED"
      ];

      users = {
        alice = [
          "META_BOB_CLASS"
          "META_HOME_CLASS"
          "META_HOME_HOST"
          "META_HOME_NIXOS_DIR"
          "META_TEST_ALICE"
          "META_TEST_HOME"
          "META_USERS_UNION"
          "META_USER_SCOPED"
        ];

        bob = [
          "META_BOB_CLASS"
          "META_HOME_CLASS"
          "META_HOME_HOST"
          "META_HOME_NIXOS_DIR"
          "META_TEST_BOB"
          "META_TEST_HOME"
          "META_USERS_UNION"
        ];
      };
    };

    workstation = {
      system = "x86_64-linux";

      # Same as laptop minus `META_ROOT_HOST', which `_meta.hosts' pins to one.
      os = [
        "META_CLASS_DARWIN"
        "META_CLASS_NIXOS"
        "META_CN"
        "META_OS_USERS"
        "META_ROOT_CLASS"
        "META_SAME_CLASS"
        "META_SHARED_ADD_NIXOS"
        "META_TEST_NIXOS"
        "META_TEST_SHARED"
      ];

      users.alice = [
        # `class' on bob's module makes it a shared home module, so it reaches
        # alice here even though bob is not a user of this host.
        "META_BOB_CLASS"
        "META_HOME_CLASS"
        "META_HOME_NIXOS_DIR"
        "META_TEST_ALICE"
        "META_TEST_HOME"
        "META_USERS_UNION"
        "META_USER_SCOPED"
      ];
    };
  };

  metaNames =
    set:
    builtins.sort builtins.lessThan (
      builtins.attrNames (lib.filterAttrs (name: _: lib.hasPrefix "META_" name) set)
    );

  # A mismatch is an evaluation error, so `nix flake check' names the
  # configuration and prints both sets.
  assertSet =
    name: actual: expected:
    if actual == expected then
      null
    else
      throw ''
        sylvan example check `${name}' failed.
        expected: ${builtins.toJSON expected}
        actual:   ${builtins.toJSON actual}
      '';
in
{
  perSystem =
    { pkgs, ... }:
    let
      system = pkgs.stdenv.hostPlatform.system;
      selected = lib.filterAttrs (_: e: e.system == system) expectations;
      nixos = config.flake.nixosConfigurations;

      # `actual' is a thunk so a mismatch reports the set instead of building.
      mkCheck =
        name: actual: expected:
        builtins.seq (assertSet name actual expected) (pkgs.runCommand name { } "touch $out");

      osCheck = host: e: {
        "meta-os-${host}" = mkCheck "meta-os-${host}" (metaNames
          nixos.${host}.config.environment.variables
        ) e.os;
      };

      homeCheck = host: user: expected: {
        "meta-home-${host}-${user}" = mkCheck "meta-home-${host}-${user}" (metaNames
          nixos.${host}.config.home-manager.users.${user}.home.sessionVariables
        ) expected;
      };
    in
    {
      checks = lib.concatMapAttrs (
        host: e: osCheck host e // lib.concatMapAttrs (homeCheck host) e.users
      ) selected;
    };
}
