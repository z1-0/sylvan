{ ... }:
{
  # `modules/home/nixos/' reaches NixOS home configs only; `_meta.class' could
  # add darwin to that set.
  home.sessionVariables.META_HOME_NIXOS_DIR = "home-nixos-dir";
}
