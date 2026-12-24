-module(util).
-export([up/1]).

up(X) -> twice(X).

twice(X) -> secret(X).

secret(X) -> X.
