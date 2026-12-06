{ ... }:
{
  # `class' also scopes home modules, by the class of the host they land on.
  _meta = {
    class = [ "nixos" ];
  };

  home.sessionVariables.META_HOME_CLASS = "home-nixos-only";
}
