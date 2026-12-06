{ ... }:
{
  # The directory gives bob; `_meta.class' adds nothing bob does not already
  # reach through the host, so this is injected once on any class bob is on.
  _meta = {
    class = [ "nixos" ];
  };

  home.sessionVariables.META_BOB_CLASS = "bob-nixos";
}
