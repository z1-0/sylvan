# sylvan

sylvan turns a directory tree into a flake. Put a host in `hosts/`, modules in `modules/`, packages in `packages/`, and sylvan builds `nixosConfigurations`, `darwinConfigurations`, and `packages.<system>` from them.

```nix
{
  inputs.sylvan.url = "github:z1-0/sylvan";

  outputs = inputs: inputs.sylvan inputs ./.;
}
```

That is the whole flake; the rest is files on disk.

## Features

- `hosts/laptop/` becomes `nixosConfigurations.laptop`, and the platform comes from the host's own modules.
- `modules/shared` applies to every host, `modules/nixos` and `modules/darwin` only to their own platform.
- Every entry in `users.users` gets a home-manager config that imports `modules/home/users/<name>/`.
- `_meta` in a module file is extracted at AST level, stripped before evaluation, and exposed as `inputs.self.lib.metaTree`, with no registry file to keep in sync.
- Placement has two independent mechanisms that are unioned: the directory a file sits in, and its `_meta` (`class`, `hosts`, `users`). A file reached by both is injected once.
- Hostname, `system.stateVersion`, and `home.stateVersion` come from defaults, so you do not write them in each host file.
- `flake/`, `flake-modules/`, or `flake-parts/` is imported as flake-parts modules, so any option sylvan does not cover stays reachable.

## Requirements

- Nix with flakes enabled.
- The `nixpkgs` input. `nix-darwin` and `home-manager` are optional: without `nix-darwin` sylvan drops darwin hosts, and without `home-manager` it attaches no home-manager modules.

## Quick start

### 1. Declare the inputs

```nix
# flake.nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nix-darwin.url = "github:nix-darwin/nix-darwin";
    home-manager.url = "github:nix-community/home-manager";
    sylvan.url = "github:z1-0/sylvan";
  };

  outputs = inputs: inputs.sylvan inputs ./.;
}
```

> [!NOTE]
> `inputs.sylvan` is a functor. Nix passes the output set itself as the first argument and sylvan ignores it, so `inputs.sylvan inputs ./.` means "flake inputs, then the directory to load". The example flake does the same with `./src` because its tree lives under `example/src/`.

### 2. Describe a host

```nix
# hosts/laptop/default.nix
{ ... }:
{
  nixpkgs.hostPlatform = "x86_64-linux";

  users.users.alice = {
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" ];
  };
}
```

`nixpkgs.hostPlatform` accepts a system string (`"x86_64-linux"`) or a platform attribute set (`{ system = "x86_64-linux"; }`, `{ config = "x86_64-unknown-linux-gnu"; }`). sylvan normalizes whatever it gets to the plain system name, so the value never leaks an ABI suffix into `systems`.

### 3. Add modules

```nix
# modules/shared/ssh.nix
{ ... }:
{
  services.openssh.enable = true;
}

# modules/nixos/boot.nix
{ ... }:
{
  boot.loader.systemd-boot.enable = true;
}

# modules/home/users/alice/git.nix
{ ... }:
{
  programs.git.settings.user.name = "Alice";
}
```

### 4. Build

```bash
nixos-rebuild switch --flake .#laptop
darwin-rebuild switch --flake .#imac
```

## Project layout

```
.
├── flake.nix
├── hosts/
│   ├── laptop/default.nix       → nixosConfigurations.laptop
│   └── imac/default.nix         → darwinConfigurations.imac
├── modules/
│   ├── shared/                  every host
│   ├── nixos/                   NixOS hosts only
│   ├── darwin/                  darwin hosts only
│   └── home/
│       ├── shared/              every user's home-manager config
│       ├── nixos/, darwin/      only that kernel's home-manager config
│       └── users/alice/         alice's home-manager config
├── packages/                     packages.<system>.<name>
├── overlays/                     overlays.<name>
└── flake/                 flake-parts modules
```

`flake/`, `flake-modules/`, and `flake-parts/` are aliases. Any that exist are imported.

| Path | How it is consumed |
| --- | --- |
| `hosts/<name>/` or `hosts/<name>.nix` | Host modules; every `.nix` file under the host is collected |
| `modules/shared/` | Added to every host's module list |
| `modules/nixos/`, `modules/darwin/` | Added only for that kernel |
| `modules/home/shared/` | `sharedModules` for every home-manager user |
| `modules/home/nixos/`, `modules/home/darwin/` | `sharedModules` for home-manager on that kernel only |
| `modules/home/users/<user>/` | `imports` for that user's home-manager config |
| anywhere else under `modules/` | Placed by `_meta` alone; see [Two ways to place a module](#two-ways-to-place-a-module) |
| `packages/*.nix` | Through `pkgs.callPackage` when the file evaluates to a function |
| `overlays/*.nix` | Exposed as flake `overlays.<name>` |
| `flake/`, `flake-modules/`, `flake-parts/` | Imported into flake-parts |

All directories are optional. Only `.nix` files are read; `packages/` and `overlays/` must be flat, while `hosts/`, `modules/`, and the flake module directory can nest.

The rows above are the first of two mechanisms. `_meta` is the second, independent of the directory, and the two are unioned: see [Two ways to place a module](#two-ways-to-place-a-module).

## How a host is assembled

1. sylvan evaluates the host's modules in a probe pass with relaxed checking, reads `nixpkgs.hostPlatform` (or the legacy `nixpkgs.system`), and collects the names in `users.users`.
2. sylvan resolves the platform with `lib.systems.elaborate`, which also accepts ABI-suffixed values such as `x86_64-linux-gnu`. Linux routes to `nixosSystem`, darwin to `darwinSystem`.
3. The module list runs in this order: the host's modules, the `networking.hostName` default, the `system.stateVersion` default, `modules/shared`, the platform modules, then the home-manager block.
4. Every discovered user gets a home-manager configuration with `useGlobalPkgs`, `useUserPackages`, the shared home modules, and that user's own directory.
5. `_meta` places modules for steps 3 and 4 alongside the directory: `enable`, `class`, `hosts`, and `users` are checked against the host being built, and the result is unioned with what the directory already places. The same `modules/` tree therefore produces a different module list per host.
6. Modules in `flake/`, `flake-modules/`, or `flake-parts/` are imported, so extra flake-parts options and outputs keep working.

> [!TIP]
> `networking.hostName` defaults to the host directory name, and `system.stateVersion` follows the platform's current release. Both are `mkDefault`, so set them explicitly when you need to pin a release.

sylvan skips a host it cannot build and warns with the reason: no platform set, a failed evaluation, a platform value that is neither a system string nor a platform attribute set, or a kernel other than Linux or darwin.

> [!IMPORTANT]
> The platform has to live in the host's own directory. sylvan picks `modules/nixos` or `modules/darwin` from that value, so reading it from `modules/` would be circular; a host that sets it elsewhere is skipped with "neither `nixpkgs.hostPlatform` nor `nixpkgs.system` is set".
>
> Keep `pkgs` out of the platform expression. The probe pass runs before a package set exists, and `nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system` is infinite recursion in plain NixOS as well.

## Metadata

Any module file may declare a top-level `_meta` attribute set:

```nix
# modules/nixos/network.nix
{ ... }:
{
  _meta = {
    description = "NetworkManager and firewall defaults";
    tags = [ "network" ];
  };

  networking.networkmanager.enable = true;
}
```

sylvan parses the file's AST, removes `_meta`, and re-imports the stripped copy, so the module never sees the attribute and strict modules keep working. The extracted values are grouped by area, and every host system can read them:

```nix
# modules/nixos/audit.nix
{ inputs, ... }:
{
  environment.etc."module-audit".text =
    inputs.self.lib.metaTree.nixos.network.meta.description;
}
```

Inside a module, `inputs.self.lib.srcTree` is the loaded source tree as written, and `inputs.self.lib.metaTree` is the extracted tree for that host's system; `inputs.self.lib.metaTreeFor pkgs` builds the extracted tree for any system.

> [!WARNING]
> Metadata extraction runs the parser/renderer through import-from-derivation, so the evaluating machine needs a working Nix build.

### Two ways to place a module

Sylvan decides where a module goes with **two independent mechanisms**, and their results are **added together**. A module reached by both is injected once.

Think of each mechanism as answering "which configurations get this file?", and the answer being the union of the two answers.

#### Mechanism 1: the directory

Where the file sits decides where it goes.

| Location | Layer | Injected into |
| --- | --- | --- |
| `modules/shared/` | OS | `nixosConfigurations` **and** `darwinConfigurations` |
| `modules/nixos/` | OS | `nixosConfigurations` |
| `modules/darwin/` | OS | `darwinConfigurations` |
| `modules/home/shared/` | home | `home-manager` of both |
| `modules/home/nixos/` | home | `home-manager` of `nixosConfigurations` |
| `modules/home/darwin/` | home | `home-manager` of `darwinConfigurations` |
| `modules/home/users/<user>/` | home | `home-manager.users.<user>` |

This is the familiar layout, and a file that declares no `_meta` is placed by it alone.

#### Mechanism 2: `_meta`

`_meta` places a module wherever it sits. **The path still decides the layer**: anything under `modules/` is an OS module, anything under `modules/home/` is a home module. What `_meta` decides is which configurations receive it.

| Key | OS module (`modules/`) | Home module (`modules/home/`) |
| --- | --- | --- |
| `class = [ "nixos" ];` | Same as `nixos/` | Same as `home/nixos/` |
| `class = [ "nixos" "darwin" ];` | Same as `shared/` | Same as `home/shared/` |
| `hosts = [ "laptop" ];` | Only laptop's configuration | Only laptop's home-manager config |
| `users = [ "alice" ];` | Ignored, with a warning | Same as `home/users/alice/` |

`hosts` names a host, so it applies to either layer: on an OS module it picks the configuration, on a home module it picks that host's home-manager. `users` names a home-manager user, so it has no meaning on an OS module.

```nix
# modules/thermal.nix
# Not in shared/, nixos/ or darwin/, so the directory places it nowhere.
# _meta.hosts is what puts it on laptop.
{ ... }:
{
  _meta = {
    hosts = [ "laptop" ];
  };

  services.thermald.enable = true;
}
```

```nix
# modules/home/work-mode.nix
# Outside shared/ and users/, so only _meta.users places it, on alice.
{ ... }:
{
  _meta = {
    users = [ "alice" ];
  };

  home.sessionVariables.WORK_MODE = "1";
}
```

```nix
# modules/home/laptop-only.nix
# `hosts' picks a host, so on a home module it picks that host's home-manager.
{ ... }:
{
  _meta = {
    hosts = [ "laptop" ];
  };

  home.sessionVariables.WORK_MODE = "1";
}
```

A file anywhere under `modules/` is read, including the root of `modules/` and of `modules/home/`.

`shared`, `nixos` and `darwin` work as a file or a directory, because the file is the module and the name says which configurations get it: `modules/shared.nix` reaches every host, just as `modules/shared/` does.

`home` and `users` do not. `modules/home/` holds home-manager modules, and `modules/home/users/` holds one directory per user, so a file with either name has nothing to attach to. sylvan rejects it:

```
error: `modules/home/users.nix' is a file, but `users' holds one directory
       per user, and a file names no user.
       Use `modules/home/users/' instead and put the module inside it.
```

That covers `modules/home.nix` and `modules/home/users.nix`. A user inside `users/` is fine as a file: `modules/home/users/alice.nix` is alice's home module, since the name already says which user it is.

#### How they combine

The two answers are unioned, never intersected. Some consequences, all intentional:

| File | Directory says | `_meta` says | Result |
| --- | --- | --- | --- |
| `modules/nixos/x.nix` + `class = [ "nixos" ]` | nixos | nixos | nixos, injected **once** |
| `modules/nixos/x.nix` + `class = [ "darwin" ]` | nixos | darwin | nixos **and** darwin |
| `modules/shared/x.nix` + `class = [ "nixos" ]` | both | nixos | both: `shared/` already means both |
| `modules/home/users/alice/x.nix` + `users = [ "bob" ]` | alice | bob | alice **and** bob |
| `modules/thermal.nix` + `hosts = [ "laptop" ]` | nowhere | laptop | laptop only |

> [!IMPORTANT]
> Because the mechanisms union, `_meta` cannot *narrow* what the directory already reaches. `modules/shared/x.nix` reaches every host whatever `_meta.hosts` says, and `modules/home/shared/x.nix` reaches every user whatever `_meta.users` says. To reach only some hosts or users, put the file where the directory does not place it, as in the two examples above.

#### Every case in `example/`

Each rule above has a file in `example/src/modules/` that exercises it. Build `.#nixosConfigurations.laptop` and read the variable the file sets. `nix flake check` in `example/` does that for every row: `example/src/flake/checks.nix` compares each configuration against the exact set of `META_*` variables it must carry, so a module that reaches too far fails as loudly as one that reaches too little.

| Rule | File | Variable |
| --- | --- | --- |
| `shared/` reaches every host | `shared/meta-test.nix` | `META_TEST_SHARED` |
| `nixos/` reaches NixOS hosts | `nixos/meta-test.nix` | `META_TEST_NIXOS` |
| `darwin/` reaches darwin hosts | `darwin/meta-test.nix` | `META_TEST_DARWIN` |
| `class` on a shared module | `shared/meta-class-nixos.nix`, `shared/meta-class-darwin.nix` | `META_CLASS_NIXOS`, `META_CLASS_DARWIN` |
| Directory and `class` agree, injected once | `nixos/meta-same-class.nix` | `META_SAME_CLASS` |
| `shared/` plus `class` stays both | `shared/meta-adds-nixos.nix` | `META_SHARED_ADD_NIXOS` |
| `enable = false` drops the module | `shared/meta-disabled.nix` | `META_DISABLED` (absent) |
| `hosts` on an OS module | `meta-root-host.nix` | `META_ROOT_HOST` |
| `class` on an OS module outside the class dirs | `meta-root-class.nix` | `META_ROOT_CLASS` |
| `users` on an OS module is ignored, with a warning | `nixos/meta-os-users.nix` | `META_OS_USERS` |
| `home/shared/` reaches every user | `home/shared/meta-test.nix` | `META_TEST_HOME` |
| `home/nixos/` reaches NixOS home configs | `home/nixos/only-nixos.nix` | `META_HOME_NIXOS_DIR` |
| `home/darwin/` reaches darwin home configs | `home/darwin/only-darwin.nix` | `META_HOME_DARWIN_DIR` |
| `class` on a home module | `home/shared/meta-class-nixos.nix` | `META_HOME_CLASS` |
| `users` on a home module | `home/meta-user-scope.nix` | `META_USER_SCOPED` |
| `hosts` on a home module | `home/meta-host-scope.nix` | `META_HOME_HOST` |
| User directory | `home/users/alice/meta-test.nix`, `home/users/bob/meta-test.nix` | `META_TEST_ALICE`, `META_TEST_BOB` |
| Directory user plus `users` adds both | `home/users/alice/meta-users-union.nix` | `META_USERS_UNION` |
| Directory user plus `class` | `home/users/bob/meta-class-add.nix` | `META_BOB_CLASS` |

`example/src/hosts/laptop` is NixOS and declares alice and bob. `example/src/hosts/workstation` is also NixOS and declares only alice, which is how `users` and `hosts` scoping shows up as a difference. `example/src/hosts/mac` is darwin and declares alice; it appears in `darwinConfigurations`, but forcing its configuration on a Linux machine hits the cross-architecture limit described under [Known limitations](#a-host-for-another-architecture-cannot-be-evaluated), so evaluate it on a darwin machine. `checks.nix` has no expectation for `mac` for that reason.

#### What `class` means

`class` is the module class a host is evaluated under, named after the `class` argument of `lib.evalModules`:

- Linux hosts are `nixos`.
- nix-darwin hosts are `darwin`.

A home module uses the class of the host it lands on, not `homeManager`.

There is no `shared` class. To reach both, list both:

```nix
_meta.class = [ "nixos" "darwin" ];
```

#### `enable` and the OS layer

`enable = false;` drops a module from both mechanisms, so it is the one key that removes rather than adds.

`users` belongs to the home layer. On an OS module it is ignored, and sylvan says so rather than dropping the module:

```
evaluation warning: `_meta.users' is ignored on OS modules; move them under `modules/home/'.
```

### Your own keys

Sylvan reads only `enable`, `class`, `hosts`, and `users`. Any other key is left alone: it is not validated, not restricted, and not reported, so a module can carry metadata that only its own consumers understand.

```nix
# modules/shared/canary.nix
{ inputs, ... }:
{
  _meta = {
    class = [ "nixos" ];
    owner = "platform-team";
    reviewBy = "2027-01-01";
    rollout = {
      stage = "canary";
      percent = 10;
    };
  };

  services.thermald.enable = true;
}
```

Those keys stay readable through `lib.metaTree`, which is the same tree every host already gets:

```nix
# modules/nixos/audit.nix
{ inputs, ... }:
{
  environment.etc."canary-owner".text =
    inputs.self.lib.metaTree.shared.canary.meta.owner;
}
```

Because nothing is checked, a misspelled scoping key is not reported: `_meta.host = [ "laptop" ];` is just another custom key. `enable = false;` still drops the module, and the class names are `nixos` and `darwin`, not `linux`.

### What `_meta` is not applied to

`hosts/`, `packages/`, `overlays/`, and the flake module directory ignore the scoping keys. Reading `_meta` there would need a package set before one exists:

- `hosts/` is evaluated before a host's platform is known.
- `packages/`, `overlays/`, and the flake module directory are evaluated before any host exists, or per system without a build machine to run the parser.

Keeping metadata extraction inside `modules/` also keeps `packages/` buildable for a system other than the one you are on, which metadata extraction would break.

> [!NOTE]
> Write `_meta` as an attribute set (`_meta = { hosts = [ "laptop" ]; };`). The dotted form `_meta.hosts = [ "laptop" ];` parses as a plain value, so sylvan treats it as having no scoping keys and applies the module everywhere.

## Overlays

sylvan exposes each file in `overlays/` as `overlays.<name>`. When a file takes `{ inputs }`, sylvan applies the flake input set first:

```nix
# overlays/tools.nix
{ inputs }: final: prev: {
  # `inputs` is your flake input set (nixpkgs, home-manager, ...)
  myTools = prev.symlinkJoin {
    name = "my-tools";
    paths = [ prev.hello prev.jq ];
  };
}
```

A plain `final: prev: ...` overlay needs no wrapper and passes through unchanged.

Like `packages/`, `overlays/` is read one level deep, but it has no guard: a directory inside it is indexed as an overlay name and only fails when something applies it. `overlays/grp/x.nix` gives `overlays.grp`, whose value throws ``attribute 'content' missing`` on first use. `nix flake check` does not catch it, because it never applies the overlay. Keep `overlays/` flat.

sylvan does not add these overlays to host `pkgs`. To apply one, add it to `nixpkgs.overlays` in a module:

```nix
{ inputs, ... }:
{
  nixpkgs.overlays = [ inputs.self.overlays.tools ];
}
```

## Packages

sylvan evaluates `packages/` once per system and passes each file through `pkgs.callPackage` when the file evaluates to a function:

```nix
# packages/hello.nix
{ pkgs, ... }:
pkgs.writeShellScriptBin "hello" "printf 'hello\n'"
```

```bash
nix build .#hello
```

## Flake outputs

| Output | Contents |
| --- | --- |
| `nixosConfigurations.<host>` | Every Linux host |
| `darwinConfigurations.<host>` | Every darwin host, when `nix-darwin` is an input |
| `packages.<system>.<name>` | From `packages/` |
| `overlays.<name>` | From `overlays/` |
| `lib.srcTree` | Loaded source tree with node names, paths, and contents |
| `lib.metaTreeFor` | `pkgs -> metadata tree` |
| anything else | Contributed by `flake/`, `flake-modules/`, or `flake-parts/` modules |

`systems` covers `x86_64-linux`, `aarch64-linux`, `x86_64-darwin`, `aarch64-darwin`, plus every platform a discovered host asks for.

## Known limitations

### A host for another architecture cannot be evaluated

Evaluating a host whose platform differs from the machine you are on fails once metadata extraction is forced:

```
error: Cannot build '/nix/store/...-cabal2nix-nix-ast.drv'.
       Reason: platform mismatch
       Required system: 'aarch64-linux'
       Current system: 'x86_64-linux'
```

The cause is in `loadMetaTree`: it builds the `modules/` tree with `nixpkgs.legacyPackages.${host.system}`, which is the *target* system. metatree runs `nix-ast`'s parser and renderer through import-from-derivation, and those run on the *build* machine, so the package set has to match the machine doing the evaluating. `pkgs.buildPackages` does not help: for `legacyPackages.aarch64-linux` it still reports `aarch64-linux`, because that set is native rather than a cross set.

Discovery still works, so the host shows up in `nixosConfigurations`; only forcing its configuration fails. Listing the hosts, and evaluating a host that matches the current machine, are unaffected.

There is no way to derive the build machine's system here. `builtins.currentSystem` is unavailable in pure evaluation, which is how a flake is evaluated:

```
$ nix eval .#lib.srcTree --apply 'x: builtins.currentSystem'
error: attribute 'currentSystem' missing
$ nix eval --impure .#lib.srcTree --apply 'x: builtins.currentSystem'
"x86_64-linux"
```

`builtins ? currentSystem` is `false` in pure evaluation too, so it cannot be probed. A default or a new flake argument would only let the caller name a system by hand, which defeats the point of deriving it automatically. Until a build-machine package set is available without one of those, a cross-architecture host needs the evaluating machine to match it, or metadata extraction to be skipped for it.

## Related projects

- [srctree-nix](https://github.com/z1-0/srctree-nix): filesystem trees and their algorithms.
- [metatree-nix](https://github.com/z1-0/metatree-nix): `_meta` extraction on top of srctree.
- [flake-parts](https://github.com/hercules-ci/flake-parts): the flake framework sylvan builds on.
