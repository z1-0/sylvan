{
  inputs,
  userInputs,
  root,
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

  inherit (builtins)
    attrNames
    concatMap
    deepSeq
    elem
    filter
    functionArgs
    hasAttr
    head
    isAttrs
    isFunction
    isString
    listToAttrs
    mapAttrs
    tail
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
      if elaborated.success && elem elaborated.value.kernel (attrNames builders) then
        {
          success = true;
          value = { inherit (elaborated.value) kernel system; };
        }
      else
        {
          success = false;
          error = unsupported;
        };

  builders = {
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
        raw = platform.value;
        resolved = resolvePlatform raw;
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

  rawTree = srctree.lib.load root;
  rootTree = if rawTree == null then { } else srctree.lib.toAttrs rawTree;

  # `{ inputs }: final: prev: { }` overlays get the flake inputs; plain overlays pass through.
  applyOverlayArgs =
    def: if isFunction def && (functionArgs def) ? inputs then def { inputs = userInputs; } else def;

  packageDefs = mapChildren (
    n:
    if n.type == "file" then
      n.content
    else
      throw "sylvan expects `packages/' to be flat, but found directory `${toString n.path}'"
  ) (rootTree.packages or null);
  overlays = mapAttrs (_: applyOverlayArgs) (childContents (rootTree.overlays or null));

  hosts = filterAttrs (_: h: h != null && !(h.kernel == "darwin" && nix-darwin == null)) (
    mapChildren discoverHost (rootTree.hosts or null)
  );

  hostsFor = kernel: filterAttrs (_: h: h.kernel == kernel) hosts;

  defaultSystems = [
    "x86_64-linux"
    "aarch64-linux"
    "x86_64-darwin"
    "aarch64-darwin"
  ];

  hostPlatforms = unique (map (h: h.system) (attrValues hosts));
  moduleSystems = unique (defaultSystems ++ hostPlatforms);

  loadMetaModules =
    pkgs:
    let
      raw = metatree.lib.load pkgs (root + "/modules");
    in
    if raw == null then { } else metatree.lib.toAttrs raw;

  metaModuleSets = genAttrs hostPlatforms (system: loadMetaModules nixpkgs.legacyPackages.${system});

  mkMetaModules = pkgs: metaModuleSets.${pkgs.system} or (loadMetaModules pkgs);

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
  # `lib.metaModules': sylvan neither validates nor restricts the set, so a
  # module may carry metadata that only its own consumers understand.
  #
  # Only an attribute set is acted on. `_meta.enable = false;' parses as a
  # plain `false' value (nix-meta reads the first `_meta' binding as written),
  # and any non-set is left alone rather than guessed at.
  moduleMeta =
    node:
    let
      m = node.meta or { };
    in
    if isAttrs m then m else { };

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
  tag =
    dir: owner: node:
    map (n: {
      inherit dir owner;
      node = n;
    }) (leaves node);

  # The children of `modules/' that the lookups below already read by name.
  # The children walk skips them so the same node is not tagged twice.
  mappedChild = mapped: c: elem c.name mapped;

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
    tag "shared" null (attrs.shared or null)
    ++ tag "nixos" null (attrs.nixos or null)
    ++ tag "darwin" null (attrs.darwin or null)
    ++ concatMap (
      c: if mappedChild [ "shared" "nixos" "darwin" "home" ] c then [ ] else tag null null c
    ) (children attrs);

  # Everything under `modules/home/', with the directory mapping attached.
  homeCandidates =
    home:
    tag "shared" null (home.shared or null)
    ++ tag "nixos" null (home.nixos or null)
    ++ tag "darwin" null (home.darwin or null)
    ++ concatMap (c: tag "users" c.name c) (
      children (
        requireDir "home/" home "users" "`users' holds one directory per user, and a file names no user."
      )
    )
    ++ concatMap (
      c: if mappedChild [ "shared" "nixos" "darwin" "users" ] c then [ ] else tag null null c
    ) (children home);

  # Whether a module in the directory `dir' reaches `ctx'. `users' is not
  # listed because it names a user rather than a class, and is matched per user.
  dirReaches =
    ctx: dir:
    dir == "shared"
    || (dir == "nixos" && ctx.class == "nixos")
    || (dir == "darwin" && ctx.class == "darwin");

  # Metadata mapping, OS layer. `class' and `hosts' both narrow, and at least
  # one has to be present or the metadata places the module nowhere.
  metaOs =
    ctx: meta:
    (hasAttr "class" meta || hasAttr "hosts" meta)
    && (if hasAttr "class" meta then elem ctx.class meta.class else true)
    && (if hasAttr "hosts" meta then elem ctx.host meta.hosts else true);

  # Metadata mapping, home layer. `users' picks the users; without it the
  # module joins `sharedModules' and reaches every user of a matching host.
  metaHomeShared =
    ctx: meta:
    (hasAttr "class" meta || hasAttr "hosts" meta)
    && !(hasAttr "users" meta)
    && (if hasAttr "class" meta then elem ctx.class meta.class else true)
    && (if hasAttr "hosts" meta then elem ctx.host meta.hosts else true);

  metaHomeUser =
    ctx: meta: user:
    hasAttr "users" meta
    && elem user meta.users
    && (if hasAttr "class" meta then elem ctx.class meta.class else true)
    && (if hasAttr "hosts" meta then elem ctx.host meta.hosts else true);

  enabled = meta: meta.enable or true;

  # One file reached by both mechanisms is injected once, keeping tree order.
  # `listToAttrs' + `attrValues' would sort by path instead, which changes the
  # order modules are evaluated in.
  dedupe =
    nodes:
    let
      go =
        seen: acc: todo:
        if todo == [ ] then
          acc
        else
          let
            n = head todo;
            key = toString n.path;
          in
          if hasAttr key seen then
            go seen acc (tail todo)
          else
            go (seen // { ${key} = true; }) (acc ++ [ n ]) (tail todo);
    in
    go { } [ ] nodes;

  # `_meta.users' means nothing outside the home layer. Reported once per
  # system, since the module tree is memoized that way, so building several
  # hosts of one system does not repeat it.
  osUsersWarnings = genAttrs hostPlatforms (
    system:
    let
      bad = filter (c: enabled (moduleMeta c.node) && hasAttr "users" (moduleMeta c.node)) (
        osCandidates metaModuleSets.${system}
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
      attrs = metaModuleSets.${host.system};
      homeNode =
        requireDir "" attrs "home"
          "`home' is the directory that holds home-manager modules, not a module target.";
      home = if homeNode == null then { } else homeNode;
      ctx = {
        host = host.name;
        class = classOf.${host.kernel};
      };

      osNodes = dedupe (
        map (c: c.node) (
          filter (
            c: enabled (moduleMeta c.node) && (dirReaches ctx c.dir || metaOs ctx (moduleMeta c.node))
          ) (osCandidates attrs)
        )
      );

      homeAll = homeCandidates home;

      sharedNodes = dedupe (
        map (c: c.node) (
          filter (
            c: enabled (moduleMeta c.node) && (dirReaches ctx c.dir || metaHomeShared ctx (moduleMeta c.node))
          ) homeAll
        )
      );

      sharedPaths = map (n: toString n.path) sharedNodes;

      userNodes =
        user:
        dedupe (
          map (c: c.node) (
            filter (
              c:
              enabled (moduleMeta c.node)
              && ((c.dir == "users" && c.owner == user) || metaHomeUser ctx (moduleMeta c.node) user)
            ) homeAll
          )
        );
    in
    {
      # `seq' forces the warning, which is computed once per system.
      os = builtins.seq osUsersWarnings.${host.system} (map (n: n.content) osNodes);
      homeShared = map (n: n.content) sharedNodes;
      homeUsers =
        user: map (n: n.content) (filter (n: !(elem (toString n.path) sharedPaths)) (userNodes user));
    };

  mkHost =
    name: host:
    let
      b = builders.${host.kernel};

      mods = hostModuleSet host;

      hostInputs = recursiveUpdate userInputs {
        self.lib.metaModules = metaModuleSets.${host.system};
      };

      osDefaults = {
        networking.hostName = mkDefault name;
      };

      hmModules = optionals (home-manager != null) [
        b.hm
        {
          home-manager = {
            extraSpecialArgs.inputs = hostInputs;
            sharedModules = mods.homeShared;
            useGlobalPkgs = true;
            useUserPackages = true;

            users = genAttrs host.users (
              u: { config, ... }: {
                home.stateVersion = mkDefault config.home.version.release;
                imports = mods.homeUsers u;
              }
            );
          };
        }
      ];
    in
    b.build {
      modules =
        host.modules
        ++ [
          osDefaults
          b.osDefaults
        ]
        ++ mods.os
        ++ hmModules;

      specialArgs.inputs = hostInputs;
    };

in
flake-parts.lib.mkFlake { inputs = userInputs; } {
  systems = moduleSystems;

  imports = leafContents (rootTree.flakeModules or null);

  flake = {
    nixosConfigurations = mapAttrs mkHost (hostsFor "linux");
    darwinConfigurations = mapAttrs mkHost (hostsFor "darwin");

    lib = {
      inherit rootTree;
      metaModulesFor = mkMetaModules;
    };

    inherit overlays;
  };

  perSystem = { pkgs, ... }: {
    packages = mapAttrs (_: def: if isFunction def then pkgs.callPackage def { } else def) packageDefs;
  };
}
