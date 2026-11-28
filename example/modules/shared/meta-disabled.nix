{ ... }:
{
  # `enable = false' keeps the file around without applying it.
  _meta = {
    enable = false;
  };

  environment.variables.META_DISABLED = "should-never-appear";
}
