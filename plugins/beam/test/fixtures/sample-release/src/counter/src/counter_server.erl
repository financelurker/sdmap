%% SPDX-FileCopyrightText: 2026 financelurker
%% SPDX-License-Identifier: AGPL-3.0-only
-module(counter_server).
-behaviour(gen_server).
-export([start_link/0, init/1, handle_call/3, handle_cast/2]).

start_link() -> gen_server:start_link(?MODULE, 0, []).
init(Count) -> {ok, Count}.
handle_call(get, _From, Count) -> {reply, Count, Count}.
handle_cast(increment, Count) -> {noreply, bump(Count)}.

bump(Count) -> Count + 1.
