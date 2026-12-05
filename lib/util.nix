let
  inherit (builtins)
    elem
    head
    tail
    ;
in
{
  # Keeps the first occurrence so tree order survives. Compare paths directly:
  # `n.path' carries a store context, so it cannot be used as an attr name.
  uniqueByPath =
    nodes:
    let
      go =
        seen: acc: todo:
        if todo == [ ] then
          acc
        else
          let
            n = head todo;
          in
          if elem n.path seen then
            go seen acc (tail todo)
          else
            go (seen ++ [ n.path ]) (acc ++ [ n ]) (tail todo);
    in
    go [ ] [ ] nodes;
}
