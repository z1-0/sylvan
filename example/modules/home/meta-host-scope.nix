{ ... }:
{
  # `_meta.hosts' works on home modules too: the module joins the home-manager
  # config of the named hosts, and no other.
  _meta = {
    hosts = [ "laptop" ];
  };

  home.sessionVariables.META_HOME_HOST = "laptop-home-only";
}
