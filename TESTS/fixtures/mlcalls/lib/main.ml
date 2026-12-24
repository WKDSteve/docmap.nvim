open Util
module T = Text

module Sub = struct
  let double n = n * 2
  let quad n = double (double n)
end

let helper n = T.pad n

let run n =
  let k = shout (helper n) in
  k |> Text.pad |> ignore;
  Sub.quad n + secret k + (up @@ k)

let shadow up n = up n

let rec even n = if n = 0 then true else odd (n - 1)
and odd n = even n

(* `after` is not defined yet here. *)
let late n = after n

let after n = n
