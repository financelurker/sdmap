%% SPDX-FileCopyrightText: 2026 financelurker
%% SPDX-License-Identifier: AGPL-3.0-only
-module(shapes).
-behaviour(gen_server).
-export([init/1, handle_call/3, handle_cast/2, area/1, apply_to/2, label/2, parse/1, tail/1,
         scale/2, ask/2, rename/2, guarded/1, squares/1, half/1]).

-record(shape, {name, sides = []}).

init(Arg) -> {ok, Arg}.
handle_call(_Request, _From, State) -> {reply, ok, State}.
handle_cast(_Request, State) -> {noreply, State}.

area({square, A}) when is_integer(A), A > 0 -> A * A;
area({rect, A, B}) -> A * B;
area(#{kind := circle, radius := R}) -> 3 * R * R;
area(_) -> error.

apply_to(F, X) -> [F(X)].

label(Name, N) -> <<"shape ", Name/binary, ":", N:16>>.

parse(<<"v1:", C/utf8, Rest/binary>>) -> {C, Rest};
parse(<<F:64/float>>) -> F;
parse(_) -> none.

tail(<<"--", Rest/binary>>) -> Rest;
tail(Other) -> Other.

scale(M, By) -> M#{scale => By}.

ask(Pid, Question) ->
    Ref = make_ref(),
    Pid ! {self(), Ref, Question},
    receive
        {Ref, Answer} -> {ok, Answer}
    after 100 -> timeout
    end.

rename(#shape{} = S, Name) -> S#shape{name = Name, sides = [1]}.

guarded(F) ->
    try lists:map(F, [1, 2]) of
        L -> {ok, L}
    catch
        error:badarg:Trace -> {error, Trace}
    after
        erlang:garbage_collect()
    end.

squares(Binary) -> << <<(X * X)>> || <<X>> <= Binary >>.

half(X) when is_float(X) -> X * 0.5 + 1.0.
