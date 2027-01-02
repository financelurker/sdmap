%% SPDX-FileCopyrightText: 2026 financelurker
%% SPDX-License-Identifier: AGPL-3.0-only
%% Native records, which Erlang/OTP 29 added.
-module(figures).
-export([new/1, area/1, grow/2, circle/1, name/1, any/1, foreign/1]).
-export_record([circle]).

-record #circle{radius = 1, name}.
-record #box{w, h = 2}.

new(R) -> #circle{radius = R, name = <<"c">>}.

area(#circle{radius = R}) when R > 0 -> {ok, 3 * R * R};
area(#box{w = W, h = H}) -> {ok, W * H};
area(_) -> error.

grow(C, N) -> C#circle{radius = C#circle.radius + N}.

circle(X) -> is_record(X, circle).

name(X) ->
    case X#circle.name of
        undefined -> none;
        N -> N
    end.

any(X) when is_record(X) -> yes;
any(_) -> no.

foreign(X) -> X#other:point.x.
