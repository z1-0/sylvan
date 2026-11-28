{ ... }:
{
  # The other class, so this never reaches the example's Linux hosts.
  _meta = {
    class = [ "darwin" ];
  };

  environment.variables.META_CLASS_DARWIN = "darwin-only";
}
