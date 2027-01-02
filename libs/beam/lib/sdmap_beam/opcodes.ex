# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Opcodes do
  @moduledoc """
  The instructions of the BEAM: the name and number of operands of each
  opcode, and what the analysis makes of it.

  The table is that of Erlang/OTP 29 (opcodes 1 to 191), taken from
  `lib/compiler/src/genop.tab` of Erlang/OTP
  (https://github.com/erlang/otp, Apache-2.0). Opcodes are only ever
  added, so it holds for the files of earlier versions too.

  Each opcode is one of:

    * `:read`: the calls, the control flow or the data flow say what it
      does;
    * `:no_effect`: it does nothing a reader of the map would miss, such as
      reserving memory, calculating with floats in registers of their own or
      marking a line for a debugger;
    * a construct (`t:construct/0`) that the analysis does not read yet:
      the map lacks what it does, and the values it makes are not known;
    * `:retired`: Erlang/OTP 24 and later do not load a file that uses it.
  """

  @typedoc """
  What the analysis does not read yet: `:fun_call` (`fun.(x)`),
  `:binary_pattern` (a part of a binary that is matched as UTF or a float,
  or as the rest), `:binary` (a binary built as by compilers before
  Erlang/OTP 25, or by a comprehension), `:tuple` (a tuple or record that
  is changed), `:on_load` (code that runs when the module is loaded),
  `:receive_marker` (a `receive` that waits for the answer to one
  request) or `:retired` (see the module's documentation).
  """
  @type construct ::
          :fun_call
          | :binary_pattern
          | :binary
          | :tuple
          | :on_load
          | :receive_marker
          | :retired

  # Derived from genop.tab of Erlang/OTP 29 (Apache-2.0), from opcode 1 on.
  @opcodes {
    {:label, 1, :read},
    {:func_info, 3, :read},
    {:int_code_end, 0, :no_effect},
    {:call, 2, :read},
    {:call_last, 3, :read},
    {:call_only, 2, :read},
    {:call_ext, 2, :read},
    {:call_ext_last, 3, :read},
    {:bif0, 2, :read},
    {:bif1, 4, :read},
    {:bif2, 5, :read},
    {:allocate, 2, :no_effect},
    {:allocate_heap, 3, :no_effect},
    {:allocate_zero, 2, :no_effect},
    {:allocate_heap_zero, 3, :no_effect},
    {:test_heap, 2, :no_effect},
    {:init, 1, :no_effect},
    {:deallocate, 1, :no_effect},
    {:return, 0, :read},
    {:send, 0, :read},
    {:remove_message, 0, :read},
    {:timeout, 0, :read},
    {:loop_rec, 2, :read},
    {:loop_rec_end, 1, :read},
    {:wait, 1, :read},
    {:wait_timeout, 2, :read},
    {:m_plus, 4, :retired},
    {:m_minus, 4, :retired},
    {:m_times, 4, :retired},
    {:m_div, 4, :retired},
    {:int_div, 4, :retired},
    {:int_rem, 4, :retired},
    {:int_band, 4, :retired},
    {:int_bor, 4, :retired},
    {:int_bxor, 4, :retired},
    {:int_bsl, 4, :retired},
    {:int_bsr, 4, :retired},
    {:int_bnot, 3, :retired},
    {:is_lt, 3, :read},
    {:is_ge, 3, :read},
    {:is_eq, 3, :read},
    {:is_ne, 3, :read},
    {:is_eq_exact, 3, :read},
    {:is_ne_exact, 3, :read},
    {:is_integer, 2, :read},
    {:is_float, 2, :read},
    {:is_number, 2, :read},
    {:is_atom, 2, :read},
    {:is_pid, 2, :read},
    {:is_reference, 2, :read},
    {:is_port, 2, :read},
    {:is_nil, 2, :read},
    {:is_binary, 2, :read},
    {:is_constant, 2, :retired},
    {:is_list, 2, :read},
    {:is_nonempty_list, 2, :read},
    {:is_tuple, 2, :read},
    {:test_arity, 3, :read},
    {:select_val, 3, :read},
    {:select_tuple_arity, 3, :read},
    {:jump, 1, :read},
    {:catch, 2, :read},
    {:catch_end, 1, :read},
    {:move, 2, :read},
    {:get_list, 3, :read},
    {:get_tuple_element, 3, :read},
    {:set_tuple_element, 3, :tuple},
    {:put_string, 3, :retired},
    {:put_list, 3, :read},
    {:put_tuple, 2, :tuple},
    {:put, 1, :tuple},
    {:badmatch, 1, :read},
    {:if_end, 0, :read},
    {:case_end, 1, :read},
    {:call_fun, 1, :fun_call},
    {:make_fun, 3, :retired},
    {:is_function, 2, :read},
    {:call_ext_only, 2, :read},
    {:bs_start_match, 2, :retired},
    {:bs_get_integer, 5, :retired},
    {:bs_get_float, 5, :retired},
    {:bs_get_binary, 5, :retired},
    {:bs_skip_bits, 4, :retired},
    {:bs_test_tail, 2, :retired},
    {:bs_save, 1, :retired},
    {:bs_restore, 1, :retired},
    {:bs_init, 2, :retired},
    {:bs_final, 2, :retired},
    {:bs_put_integer, 5, :binary},
    {:bs_put_binary, 5, :binary},
    {:bs_put_float, 5, :binary},
    {:bs_put_string, 2, :binary},
    {:bs_need_buf, 1, :retired},
    {:fclearerror, 0, :no_effect},
    {:fcheckerror, 1, :no_effect},
    {:fmove, 2, :no_effect},
    {:fconv, 2, :no_effect},
    {:fadd, 4, :no_effect},
    {:fsub, 4, :no_effect},
    {:fmul, 4, :no_effect},
    {:fdiv, 4, :no_effect},
    {:fnegate, 3, :no_effect},
    {:make_fun2, 1, :read},
    {:try, 2, :read},
    {:try_end, 1, :read},
    {:try_case, 1, :read},
    {:try_case_end, 1, :read},
    {:raise, 2, :read},
    {:bs_init2, 6, :binary},
    {:bs_bits_to_bytes, 3, :retired},
    {:bs_add, 5, :binary},
    {:apply, 1, :read},
    {:apply_last, 2, :read},
    {:is_boolean, 2, :read},
    {:is_function2, 3, :read},
    {:bs_start_match2, 5, :binary_pattern},
    {:bs_get_integer2, 7, :read},
    {:bs_get_float2, 7, :binary_pattern},
    {:bs_get_binary2, 7, :read},
    {:bs_skip_bits2, 5, :read},
    {:bs_test_tail2, 3, :read},
    {:bs_save2, 2, :binary_pattern},
    {:bs_restore2, 2, :binary_pattern},
    {:gc_bif1, 5, :read},
    {:gc_bif2, 6, :read},
    {:bs_final2, 2, :retired},
    {:bs_bits_to_bytes2, 2, :retired},
    {:put_literal, 2, :retired},
    {:is_bitstr, 2, :read},
    {:bs_context_to_binary, 1, :binary_pattern},
    {:bs_test_unit, 3, :binary_pattern},
    {:bs_match_string, 4, :read},
    {:bs_init_writable, 0, :binary},
    {:bs_append, 8, :binary},
    {:bs_private_append, 6, :binary},
    {:trim, 2, :read},
    {:bs_init_bits, 6, :binary},
    {:bs_get_utf8, 5, :binary_pattern},
    {:bs_skip_utf8, 4, :binary_pattern},
    {:bs_get_utf16, 5, :binary_pattern},
    {:bs_skip_utf16, 4, :binary_pattern},
    {:bs_get_utf32, 5, :binary_pattern},
    {:bs_skip_utf32, 4, :binary_pattern},
    {:bs_utf8_size, 3, :binary},
    {:bs_put_utf8, 3, :binary},
    {:bs_utf16_size, 3, :binary},
    {:bs_put_utf16, 3, :binary},
    {:bs_put_utf32, 3, :binary},
    {:on_load, 0, :on_load},
    {:recv_mark, 1, :receive_marker},
    {:recv_set, 1, :receive_marker},
    {:gc_bif3, 7, :read},
    {:line, 1, :read},
    {:put_map_assoc, 5, :read},
    {:put_map_exact, 5, :read},
    {:is_map, 2, :read},
    {:has_map_fields, 3, :read},
    {:get_map_elements, 3, :read},
    {:is_tagged_tuple, 4, :read},
    {:build_stacktrace, 0, :read},
    {:raw_raise, 0, :read},
    {:get_hd, 2, :read},
    {:get_tl, 2, :read},
    {:put_tuple2, 2, :read},
    {:bs_get_tail, 3, :binary_pattern},
    {:bs_start_match3, 4, :read},
    {:bs_get_position, 3, :read},
    {:bs_set_position, 2, :read},
    {:swap, 2, :read},
    {:bs_start_match4, 4, :read},
    {:make_fun3, 3, :read},
    {:init_yregs, 1, :no_effect},
    {:recv_marker_bind, 2, :receive_marker},
    {:recv_marker_clear, 1, :receive_marker},
    {:recv_marker_reserve, 1, :receive_marker},
    {:recv_marker_use, 1, :receive_marker},
    {:bs_create_bin, 6, :read},
    {:call_fun2, 3, :fun_call},
    {:nif_start, 0, :no_effect},
    {:badrecord, 1, :read},
    {:update_record, 5, :tuple},
    {:bs_match, 3, :read},
    {:executable_line, 2, :no_effect},
    {:debug_line, 4, :no_effect},
    {:bif3, 6, :read},
    {:is_any_native_record, 2, :read},
    {:is_native_record, 4, :read},
    {:get_record_elements, 3, :read},
    {:put_record, 6, :read},
    {:is_record_accessible, 3, :read},
    {:get_record_field, 5, :read}
  }

  @doc """
  The name, the number of operands and the class of an opcode, or `nil` for
  one that is not known.

      iex> SdmapBeam.Opcodes.info(64)
      {:move, 2, :read}
      iex> SdmapBeam.Opcodes.info(75)
      {:call_fun, 1, :fun_call}
      iex> SdmapBeam.Opcodes.info(250)
      nil
  """
  @spec info(pos_integer()) ::
          {atom(), non_neg_integer(), :read | :no_effect | construct()} | nil
  def info(opcode) when opcode in 1..tuple_size(@opcodes)//1, do: elem(@opcodes, opcode - 1)
  def info(_opcode), do: nil
end
