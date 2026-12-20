%% SPDX-FileCopyrightText: 2026 financelurker
%% SPDX-License-Identifier: AGPL-3.0-only

%% @doc Decodes one level of the Protocol Buffers wire format: the fields
%% of a message, in the order of the input, without knowing its schema.
%%
%% The input is untrusted. The decoder never raises: a truncated or
%% malformed input, a varint longer than ten bytes, a field number out of
%% range, a group (wire types 3 and 4, deprecated) or more fields than
%% `MaxFields' give `{error, Reason}'.
-module(sdmap_protobuf_wire_decoder).

-export([decode/2]).

-export_type([field/0, reason/0]).

-type wire_value() ::
    {varint, non_neg_integer()}
    | {i64, binary()}
    | {len, binary()}
    | {i32, binary()}.

-type field() :: {pos_integer(), wire_value()}.

-type reason() ::
    truncated | bad_varint | bad_field_number | {unsupported_wire_type, 0..7} | too_many_fields.

%% @doc The fields of `Bin', at most `MaxFields' of them.
-spec decode(binary(), non_neg_integer()) -> {ok, [field()]} | {error, reason()}.
decode(Bin, MaxFields) when is_binary(Bin), is_integer(MaxFields), MaxFields >= 0 ->
    fields(Bin, MaxFields, []).

fields(<<>>, _Left, Acc) ->
    {ok, lists:reverse(Acc)};
fields(_Bin, 0, _Acc) ->
    {error, too_many_fields};
fields(Bin, Left, Acc) ->
    case varint(Bin) of
        {ok, Key, Rest} ->
            Number = Key bsr 3,
            case Number >= 1 andalso Number =< 536870911 of
                true -> value(Key band 7, Number, Rest, Left, Acc);
                false -> {error, bad_field_number}
            end;
        Error ->
            Error
    end.

value(0, Number, Bin, Left, Acc) ->
    case varint(Bin) of
        {ok, V, Rest} -> fields(Rest, Left - 1, [{Number, {varint, V}} | Acc]);
        Error -> Error
    end;
value(1, Number, <<V:8/binary, Rest/binary>>, Left, Acc) ->
    fields(Rest, Left - 1, [{Number, {i64, V}} | Acc]);
value(2, Number, Bin, Left, Acc) ->
    case varint(Bin) of
        {ok, Size, Rest} when byte_size(Rest) >= Size ->
            <<V:Size/binary, After/binary>> = Rest,
            fields(After, Left - 1, [{Number, {len, V}} | Acc]);
        {ok, _Size, _Rest} ->
            {error, truncated};
        Error ->
            Error
    end;
value(5, Number, <<V:4/binary, Rest/binary>>, Left, Acc) ->
    fields(Rest, Left - 1, [{Number, {i32, V}} | Acc]);
value(Type, _Number, _Bin, _Left, _Acc) when Type =:= 1; Type =:= 5 ->
    {error, truncated};
value(Type, _Number, _Bin, _Left, _Acc) ->
    {error, {unsupported_wire_type, Type}}.

%% A base 128 varint of at most ten bytes.
varint(Bin) -> varint(Bin, 0, 0).

varint(_Bin, 10, _Acc) ->
    {error, bad_varint};
varint(<<1:1, B:7, Rest/binary>>, N, Acc) ->
    varint(Rest, N + 1, Acc bor (B bsl (7 * N)));
varint(<<0:1, B:7, Rest/binary>>, N, Acc) ->
    {ok, Acc bor (B bsl (7 * N)), Rest};
varint(<<>>, _N, _Acc) ->
    {error, truncated}.
