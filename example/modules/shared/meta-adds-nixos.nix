{ ... }:
{
  # `shared/' reaches both classes. Adding `nixos' cannot narrow that, because
  # the two mechanisms are unioned: the module still reaches darwin as well.
  _meta = {
    class = [ "nixos" ];
  };

  environment.variables.META_SHARED_ADD_NIXOS = "still-both-classes";
}
