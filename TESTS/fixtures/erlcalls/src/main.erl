-module(main).
-export([run/1]).
-import(util, [up/1]).
-include("helpers.hrl").

run(0) ->
    ?MODULE:helper(0),
    text:pad(1);
run(N) ->
    up(N),
    util:secret(N),
    main:helper(N),
    included(N),
    lists:map(fun helper/1, [N]),
    M = text,
    M:pad(length([helper(N)])).

helper(N) -> N.
