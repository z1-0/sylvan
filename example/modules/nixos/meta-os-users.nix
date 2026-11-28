{ ... }:
{
  # `users' belongs to the home layer. On an OS module sylvan ignores it and
  # warns, rather than dropping the module.
  _meta = {
    users = [ "alice" ];
  };

  environment.variables.META_OS_USERS = "still-an-os-module";
}
