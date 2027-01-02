// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

const page = (
  <Layout.Main<Owner> title="Owners &amp; pets" size={2} open {...props} data-x='a"b' xlink:href="#">
    Text with {name} and {/* nothing */} "quotes" {...items}
    <br />
    <></>
    {owners.map((owner) => <li key={owner.id}>{owner.name}</li>)}
    <Icon label=<b>x</b> />
  </Layout.Main>
);
const arrow = <T,>(x: T) => x, extended = <T extends object>(x: T) => <p>{x as string}</p>;
const compared = a < b;
