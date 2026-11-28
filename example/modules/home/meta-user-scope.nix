{ ... }:
{
  # Outside shared/ and users/, so only `_meta.users' places this, on alice.
  _meta = {
    users = [ "alice" ];
  };

  home.sessionVariables.META_USER_SCOPED = "alice-only";
}
