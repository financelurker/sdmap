%% SPDX-FileCopyrightText: 2026 financelurker
%% SPDX-License-Identifier: AGPL-3.0-only
{application,greeter,
             [{modules,['Elixir.Greeter','Elixir.Greeter.Banner',
                        'Elixir.Greeter.Failure',
                        'Elixir.Greeter.Hello','Elixir.Greeter.Point',
                        'Elixir.Greeter.Size','Elixir.Greeter.Size.List',
                        'Elixir.Greeter.Store']},
              {optional_applications,[]},
              {applications,[kernel,stdlib,elixir,counter]},
              {description,"Greets people."},
              {registered,[]},
              {vsn,"0.1.0"}]}.
