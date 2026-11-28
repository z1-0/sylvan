{ ... }:
{
  # Not under shared/, nixos/ or darwin/, so the directory places this nowhere.
  # `_meta.hosts' is what puts it on laptop.
  _meta = {
    hosts = [ "laptop" ];
  };

  environment.variables.META_ROOT_HOST = "laptop-only";
}
