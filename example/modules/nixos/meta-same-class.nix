{ ... }:
{
  # The directory already reaches every NixOS host, and `_meta.class' names the
  # same set. Both mechanisms agree, so the module is injected once.
  _meta = {
    class = [ "nixos" ];
  };

  environment.variables.META_SAME_CLASS = "injected-once";
}
