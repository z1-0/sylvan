{ ... }:
{
  # `class' narrows a shared module to hosts evaluated as that module class.
  _meta = {
    class = [ "nixos" ];
  };

  environment.variables.META_CLASS_NIXOS = "nixos-only";
}
