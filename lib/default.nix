{
  inputs,
  userInputs,
  src,
}:

let
  nixpkgs = userInputs.nixpkgs;

  nix-darwin = userInputs.nix-darwin or null;
  home-manager = userInputs.home-manager or null;

  inherit (inputs) flake-parts metatree srctree;

  nixpkgsLib = flake-parts.inputs.nixpkgs-lib.lib;

  inherit (nixpkgsLib)
    attrValues
    evalModules
    filterAttrs
    genAttrs
    mkDefault
    mkForce
    mkOption
    nameValuePair
    optionals
    recursiveUpdate
    types
    unique
    warn
    ;

  util = import ./util.nix;

  inherit (builtins)
    attrNames
    concatMap
    deepSeq
    elem
    filter
    functionArgs
    hasAttr
    isAttrs
    isFunction
    isString
    listToAttrs
    mapAttrs
    tryEval
    typeOf
    ;

  leaves = node: if node == null then [ ] else srctree.lib.alg.leaves node;

  leafContents = node: map (n: n.content) (leaves node);

  children = node: if node == null then [ ] else node.children or [ ];

  mapChildren = f: node: listToAttrs (map (c: nameValuePair c.name (f c)) (children node));

  childContents = mapChildren (n: n.content);

  # Kernel and system of the platform a host declares, or why it has none.
  #
  # { success = true;  value = { kernel; system; }; }
  # { success = false; error = "why the host cannot be built"; }
  resolvePlatform =
    platform:
    let
      declared =
        if isString platform then
          platform
        else if isAttrs platform then
          platform.config or platform.system or null
        else
          null;

      error =
        if isString declared then
          null
        else if isAttrs platform then
          if declared == null then
            "`nixpkgs.hostPlatform' / `nixpkgs.system' is an attribute set without a string `config' or `system'."
          else
            "`nixpkgs.hostPlatform' / `nixpkgs.system' is an attribute set whose `config' / `system' is of type ${typeOf declared}."
        else
          "`nixpkgs.hostPlatform' / `nixpkgs.system' is a value of type ${typeOf platform}.";

      unsupported = "it targets `${declared}', but only NixOS and nix-darwin hosts are supported.";
    in
    if error != null then
      {
        success = false;
        inherit error;
      }
    else
      let
        elaborated = tryDeep (
          let
            e = nixpkgsLib.systems.elaborate platform;
          in
          {
            inherit (e) system;
            kernel = e.parsed.kernel.name;
          }
        );
      in
      if elaborated.success && elem elaborated.value.kernel (attrNames kernels) then
        {
          success = true;
          value = { inherit (elaborated.value) kernel system; };
        }
      else
        {
          success = false;
          error = unsupported;
        };

  kernels = {
    linux = {
      build = nixpkgs.lib.nixosSystem;
      hm = home-manager.nixosModules.home-manager;

      osDefaults =
        { config, ... }:
        {
          system.stateVersion = mkDefault config.system.nixos.release;
        };
    };

    darwin = {
      build = nix-darwin.lib.darwinSystem;
      hm = home-manager.darwinModules.home-manager;

      osDefaults =
        { config, ... }:
        {
          system.stateVersion = mkDefault config.system.maxStateVersion;
        };
    };
  };

  tryDeep = v: tryEval (deepSeq v v);

  probeModule = {
    options = {
      nixpkgs.hostPlatform = mkOption {
        type = types.unspecified;
        default = null;
      };

      nixpkgs.system = mkOption {
        type = types.unspecified;
        default = null;
      };

      users.users = mkOption {
        type = types.unspecified;
        default = { };
      };
    };

    config._module.check = mkForce false;
  };

  probeHost =
    modules:
    let
      cfg =
        (evalModules {
          modules = modules ++ [ probeModule ];

          specialArgs.inputs = userInputs;
        }).config;

      platform =
        if cfg.nixpkgs.hostPlatform != null then cfg.nixpkgs.hostPlatform else cfg.nixpkgs.system;
    in
    {
      inherit platform;
      users = attrNames cfg.users.users;
    };

  discoverHost =
    node:
    let
      modules = leafContents node;
      probe = probeHost modules;
      platform = tryDeep probe.platform;
    in
    if !platform.success then
      warn "sylvan skipped host `${node.name}' because evaluating `nixpkgs.hostPlatform' / `nixpkgs.system' failed." null
    else if platform.value == null then
      warn "sylvan skipped host `${node.name}' because neither `nixpkgs.hostPlatform' nor `nixpkgs.system' is set." null
    else
      let
        declared = platform.value;
        resolved = resolvePlatform declared;
      in
      if !resolved.success then
        warn "sylvan skipped host `${node.name}' because ${resolved.error}" null
      else
        {
          inherit modules;
          inherit (node) name;
          inherit (probe) users;
          inherit (resolved.value) kernel system;
        };

  srcTreeRaw = srctree.lib.load src;
  srcTree = if srcTreeRaw == null then { } else srctree.lib.toAttrs srcTreeRaw;

  # The `modules/' node out of the raw tree, not the `toAttrs' index in
  # `srcTree': `withMeta' rewrites the leaves, so an index taken first
  # would go stale. Full-path equality pins the direct child; a bare
  # name match in `find' could hit a nested `modules/' first.
  metaTreeRaw =
    if srcTreeRaw == null then
      null
    else
      srctree.lib.alg.find (
        n: n.path == srcTreeRaw.path + "/modules" || n.path == srcTreeRaw.path + "/modules.nix"
      ) srcTreeRaw;

  # `{ inputs }: final: prev: { }` overlays get the flake inputs; plain overlays pass through.
  applyOverlayArgs =
    def: if isFunction def && (functionArgs def) ? inputs then def { inputs = userInputs; } else def;

  packageDefs = mapChildren (
    n:
    if n.type == "file" then
      n.content
    else
      throw "sylvan expects `packages/' to be flat, but found directory `${toString n.path}'"
  ) (srcTree.packages or null);

  overlays = mapAttrs (_: applyOverlayArgs) (childContents (srcTree.overlays or null));

  hosts = filterAttrs (_: h: h != null && !(h.kernel == "darwin" && nix-darwin == null)) (
    mapChildren discoverHost (srcTree.hosts or null)
  );

  hostsFor = kernel: filterAttrs (_: h: h.kernel == kernel) hosts;

  defaultSystems = [
    "x86_64-linux"
    "aarch64-linux"
    "x86_64-darwin"
    "aarch64-darwin"
  ];

  hostSystems = unique (map (h: h.system) (attrValues hosts));
  flakeSystems = unique (defaultSystems ++ hostSystems);

  # `withMeta' on the already loaded `modules/' subtree: same _meta
  # extraction and stripping `load' would do, one tree walk fewer.
  loadMetaTree =
    pkgs:
    if metaTreeRaw == null then
      { }
    else if metaTreeRaw.type != "dir" then
      throw "`modules.nix' is a file, but `modules/' must be a directory holding the modules."
    else
      metatree.lib.toAttrs (metatree.lib.withMeta pkgs metaTreeRaw);

  metaTreeBySystem = genAttrs hostSystems (system: loadMetaTree nixpkgs.legacyPackages.${system});

  metaTreeFor = pkgs: metaTreeBySystem.${pkgs.system} or (loadMetaTree pkgs);

  # `_meta' a module may carry to reach configurations its directory does not.
  #
  # Two mechanisms decide where a module goes, and they add up:
  #
  #   directory  `modules/nixos/' reaches every NixOS host, `modules/shared/'
  #              reaches every host, and so on
  #   metadata   `_meta.class', `_meta.hosts', `_meta.users'
  #
  # A module reached by both is injected once. Every key is optional, and a key
  # that is absent adds nothing:
  #
  # { enable = false;         # drop the module entirely
  #   class = [ "darwin" ];   # reach hosts of that module class
  #   hosts = [ "laptop" ];   # reach those hosts
  #   users = [ "alice" ];    # reach those home-manager users
  # }
  #
  # `class' takes `nixos' and `darwin'. To reach both, list both, as in
  # `class = [ "nixos" "darwin" ]'; there is no `shared' class.
  #
  # `users' belongs to the home layer. On an OS module it is ignored, and
  # sylvan says so rather than dropping it silently.
  #
  # Other keys are kept as written and stay readable through
  # `lib.metaTree': sylvan neither validates nor restricts the set, so a
  # module may carry metadata that only its own consumers understand.
  #
  # `_meta' is an attribute set, or null when the file carries none.
  moduleMeta =
    node:
    let
      m = node.meta or null;
    in
    if m == null then
      { }
    else if isAttrs m then
      m
    else
      throw ''
        sylvan reads `_meta' as an attribute set, but `${toString node.path}' has a value of type ${typeOf m}.
        Write `_meta = { ... };' instead of `_meta = <value>;'.
      '';

  # Module class a host's configuration is evaluated under, named after the
  # `class' argument of `lib.evalModules'. Linux hosts are `nixos', nix-darwin
  # hosts are `darwin'.
  classOf = {
    linux = "nixos";
    darwin = "darwin";
  };

  # A module paired with the directory mapping it carries. `dir' is null for a
  # file outside the mapped directories, which the directory alone does not
  # place anywhere; `owner' names the user for `modules/home/users/<owner>/'.
  tagByDir =
    dir: owner: node:
    map (n: {
      inherit dir owner;
      node = n;
    }) (leaves node);

  # The children of `modules/' that the lookups below already read by name.
  # The children walk skips them so the same node is not tagged twice.
  isMappedChild = mapped: c: elem c.name mapped;

  # Read `attrs.${name}', but refuse a file.
  #
  # `modules/shared.nix' is fine: the file is the module, and `shared' says
  # which configurations get it. `modules/home.nix' is not: `home' is not a
  # module target, it is the directory that holds home-manager modules, and a
  # file cannot hold them. `modules/home/users.nix' fails the same way, because
  # `users' holds one directory per user and a file names no user.
  #
  # `why' states that reason for the file the user wrote, and `where' is the
  # path leading up to it.
  requireDir =
    where: attrs: name: why:
    let
      n = attrs.${name} or null;
    in
    if n != null && n.type != "dir" then
      throw ''
        `modules/${where}${name}.nix' is a file, but ${why}
        Use `modules/${where}${name}/' instead and put the module inside it.
      ''
    else
      n;

  # Everything under `modules/', with the directory mapping attached. `home/'
  # is left out here because it holds home-manager modules.
  #
  # `shared', `nixos' and `darwin' are read straight off `attrs', so a file and
  # a directory work the same: `modules/shared.nix' reaches every host just as
  # `modules/shared/' does. srctree rejects the case where both exist at once.
  osCandidates =
    attrs:
    tagByDir "shared" null (attrs.shared or null)
    ++ tagByDir "nixos" null (attrs.nixos or null)
    ++ tagByDir "darwin" null (attrs.darwin or null)
    ++ concatMap (
      c: if isMappedChild [ "shared" "nixos" "darwin" "home" ] c then [ ] else tagByDir null null c
    ) (children attrs);

  # Everything under `modules/home/', with the directory mapping attached.
  homeCandidates =
    home:
    tagByDir "shared" null (home.shared or null)
    ++ tagByDir "nixos" null (home.nixos or null)
    ++ tagByDir "darwin" null (home.darwin or null)
    ++ concatMap (c: tagByDir "users" c.name c) (
      children (
        requireDir "home/" home "users" "`users' holds one directory per user, and a file names no user."
      )
    )
    ++ concatMap (
      c: if isMappedChild [ "shared" "nixos" "darwin" "users" ] c then [ ] else tagByDir null null c
    ) (children home);

  # Whether the directory `dir' matches `hostCtx'. `users' is not listed
  # because it names a user rather than a class, and is matched per user.
  dirMatches =
    hostCtx: dir:
    dir == "shared"
    || (dir == "nixos" && hostCtx.class == "nixos")
    || (dir == "darwin" && hostCtx.class == "darwin");

  # The `class' and `hosts' narrowing every layer shares. A key that is absent
  # does not narrow, so it matches.
  metaMatchesHost =
    hostCtx: meta:
    (if hasAttr "class" meta then elem hostCtx.class meta.class else true)
    && (if hasAttr "hosts" meta then elem hostCtx.host meta.hosts else true);

  # Metadata mapping, OS layer. `class' and `hosts' both narrow, and at least
  # one has to be present or the metadata matches no host.
  metaMatchesOs =
    hostCtx: meta: (hasAttr "class" meta || hasAttr "hosts" meta) && metaMatchesHost hostCtx meta;

  # Metadata mapping, home layer. `users' picks the users; without it the
  # module joins `sharedModules' and reaches every user of a matching host.
  metaMatchesHomeShared =
    hostCtx: meta:
    (hasAttr "class" meta || hasAttr "hosts" meta)
    && !(hasAttr "users" meta)
    && metaMatchesHost hostCtx meta;

  metaMatchesHomeUser =
    hostCtx: meta: user:
    hasAttr "users" meta && elem user meta.users && metaMatchesHost hostCtx meta;

  metaEnabled = meta: meta.enable or true;

  # `_meta.users' means nothing outside the home layer. Reported once per
  # system, since the module tree is memoized that way, so building several
  # hosts of one system does not repeat it.
  osUsersWarning = genAttrs hostSystems (
    system:
    let
      bad = filter (c: metaEnabled (moduleMeta c.node) && hasAttr "users" (moduleMeta c.node)) (
        osCandidates metaTreeBySystem.${system}
      );
    in
    if bad == [ ] then
      null
    else
      warn "`_meta.users' is ignored on OS modules; move them under `modules/home/'. Modules: ${toString (map (c: c.node.name) bad)}" null
  );

  # Everything `modules/' holds for one host, placed by both mechanisms.
  #
  # Selection is per host because `class' and `hosts' name a host; the module
  # tree itself stays memoized per system, so this costs no extra IFD.
  hostModuleSet =
    host:
    let
      attrs = metaTreeBySystem.${host.system};
      homeNode =
        requireDir "" attrs "home"
          "`home' is the directory that holds home-manager modules, not a module target.";
      home = if homeNode == null then { } else homeNode;
      hostCtx = {
        host = host.name;
        class = classOf.${host.kernel};
      };

      osNodes = util.uniqueByPath (
        map (c: c.node) (
          filter (
            c:
            metaEnabled (moduleMeta c.node)
            && (dirMatches hostCtx c.dir || metaMatchesOs hostCtx (moduleMeta c.node))
          ) (osCandidates attrs)
        )
      );

      homeAll = homeCandidates home;

      sharedNodes = util.uniqueByPath (
        map (c: c.node) (
          filter (
            c:
            metaEnabled (moduleMeta c.node)
            && (dirMatches hostCtx c.dir || metaMatchesHomeShared hostCtx (moduleMeta c.node))
          ) homeAll
        )
      );

      sharedPaths = map (n: toString n.path) sharedNodes;

      userNodes =
        user:
        util.uniqueByPath (
          map (c: c.node) (
            filter (
              c:
              metaEnabled (moduleMeta c.node)
              && ((c.dir == "users" && c.owner == user) || metaMatchesHomeUser hostCtx (moduleMeta c.node) user)
            ) homeAll
          )
        );
    in
    {
      # `seq' forces the warning, which is computed once per system.
      os = builtins.seq osUsersWarning.${host.system} (map (n: n.content) osNodes);
      homeShared = map (n: n.content) sharedNodes;
      homeUsers =
        user: map (n: n.content) (filter (n: !(elem (toString n.path) sharedPaths)) (userNodes user));
    };

  mkHost =
    host:
    let
      kernelBuilder = kernels.${host.kernel};

      moduleSet = hostModuleSet host;

      hostInputs = recursiveUpdate userInputs {
        self.lib.metaTree = metaTreeBySystem.${host.system};
      };

      hostDefaults = {
        networking.hostName = mkDefault host.name;
      };

      hmModules = optionals (home-manager != null) [
        kernelBuilder.hm
        {
          home-manager = {
            extraSpecialArgs.inputs = hostInputs;
            sharedModules = moduleSet.homeShared;
            useGlobalPkgs = true;
            useUserPackages = true;

            users = genAttrs host.users (
              u: { config, ... }: {
                home.stateVersion = mkDefault config.home.version.release;
                imports = moduleSet.homeUsers u;
              }
            );
          };
        }
      ];
    in
    kernelBuilder.build {
      modules =
        host.modules
        ++ [
          hostDefaults
          kernelBuilder.osDefaults
        ]
        ++ moduleSet.os
        ++ hmModules;

      specialArgs.inputs = hostInputs;
    };

in
flake-parts.lib.mkFlake { inputs = userInputs; } {
  systems = flakeSystems;

  # A file named `flake' is the root flake.nix itself when src is the
  # project root; importing it as a module fails on its `inputs' attribute.
  imports =
    concatMap
      (
        dir:
        let
          node = srcTree.${dir} or null;
        in
        if node == null || (dir == "flake" && node.type == "file") then [ ] else leafContents node
      )
      [
        "flake"
        "flake-modules"
        "flake-parts"
      ];

  flake = {
    nixosConfigurations = mapAttrs (_: mkHost) (hostsFor "linux");
    darwinConfigurations = mapAttrs (_: mkHost) (hostsFor "darwin");

    lib = {
      inherit srcTree metaTreeFor;
    };

    inherit overlays;
  };

  perSystem = { pkgs, ... }: {
    packages = mapAttrs (_: def: if isFunction def then pkgs.callPackage def { } else def) packageDefs;
  };
}
