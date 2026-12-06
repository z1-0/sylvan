{ ... }:
{
  # The directory gives alice; `_meta.users' adds bob. Both get it.
  _meta = {
    users = [ "bob" ];
  };

  home.sessionVariables.META_USERS_UNION = "alice-and-bob";
}
