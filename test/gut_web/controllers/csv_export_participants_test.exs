defmodule GutWeb.CsvExportParticipantsTest do
  use GutWeb.FeatureCase

  @endpoint GutWeb.Endpoint
  import Phoenix.ConnTest, only: [get: 2]

  @system_actor Gut.system_actor("test")

  defp register(workshop, participant) do
    {:ok, participation} =
      Gut.Conference.register_for_workshop(
        %{workshop_id: workshop.id, workshop_participant_id: participant.id},
        actor: @system_actor
      )

    participation
  end

  defp rows(resp) do
    [header | rows] = resp.resp_body |> String.trim_leading("﻿") |> String.split("\r\n")
    {String.split(header, ";"), Enum.map(rows, &String.split(&1, ";"))}
  end

  setup do
    room = generate(workshop_room(name: "Main Hall", limit: 30))

    # A participant may only hold one seat per timeslot and a room hosts one
    # workshop per timeslot, so each workshop gets its own slot.
    workshops =
      ["Elixir 101", "Nerves", "Phoenix", "Ash"]
      |> Enum.with_index()
      |> Enum.map(fn {name, i} ->
        slot =
          generate(
            workshop_timeslot(
              name: "Slot #{i + 1}",
              start: DateTime.add(~U[2026-09-10 09:00:00Z], i, :day),
              end: DateTime.add(~U[2026-09-10 12:00:00Z], i, :day)
            )
          )

        generate(
          workshop(
            name: name,
            limit: 10,
            workshop_room_id: room.id,
            workshop_timeslot_id: slot.id
          )
        )
      end)

    %{workshops: workshops}
  end

  test "one row per workshop participation, none for participants without any", %{
    conn: conn,
    workshops: workshops
  } do
    busy = generate(workshop_participant(name: "Busy Bee"))
    idle = generate(workshop_participant(name: "Idle Ida"))
    Enum.each(workshops, &register(&1, busy))

    resp = get(conn, "/export/participants")

    assert resp.status == 200
    assert Plug.Conn.get_resp_header(resp, "content-type") |> hd() =~ "text/csv"
    assert Plug.Conn.get_resp_header(resp, "content-disposition") |> hd() =~ "participants.csv"

    {header, data} = rows(resp)

    assert header == [
             "Name",
             "Email",
             "Phone",
             "Workshop",
             "Status",
             "Room",
             "Timeslot",
             "Timeslot Start",
             "Registered At"
           ]

    assert length(data) == 4
    assert Enum.all?(data, &(hd(&1) == "Busy Bee"))

    assert Enum.map(data, &Enum.at(&1, 3)) |> Enum.sort() == [
             "Ash",
             "Elixir 101",
             "Nerves",
             "Phoenix"
           ]

    refute resp.resp_body =~ "Idle Ida"
    refute resp.resp_body =~ idle.name
  end

  test "includes contact details, status, room and timeslot", %{
    conn: conn,
    workshops: [workshop | _]
  } do
    user = generate(user(email: "bee@example.com", role: :attendee))

    participant =
      generate(
        workshop_participant(name: "Busy Bee", phone_number: "+46 70 123", user_id: user.id)
      )

    register(workshop, participant)

    {_header, [row]} = rows(get(conn, "/export/participants"))

    assert Enum.take(row, 8) == [
             "Busy Bee",
             "bee@example.com",
             "+46 70 123",
             "Elixir 101",
             "registered",
             "Main Hall",
             "Slot 1",
             "2026-09-10 09:00 UTC"
           ]
  end

  test "rows are grouped by participant name", %{conn: conn, workshops: [a, b | _]} do
    zed = generate(workshop_participant(name: "Zed"))
    amy = generate(workshop_participant(name: "amy"))
    register(a, zed)
    register(b, amy)
    register(b, zed)
    register(a, amy)

    {_header, data} = rows(get(conn, "/export/participants"))

    assert Enum.map(data, &hd/1) == ["amy", "amy", "Zed", "Zed"]
  end

  test "filters by name, phone_number and status", %{conn: conn, workshops: [workshop | _]} do
    tiny = generate(workshop(name: "Tiny", limit: 1))
    alice = generate(workshop_participant(name: "Alice", phone_number: "111"))
    bob = generate(workshop_participant(name: "Bob", phone_number: "222"))
    register(workshop, alice)
    register(workshop, bob)
    register(tiny, alice)
    register(tiny, bob)

    by_name = get(conn, "/export/participants?name=ali")
    assert by_name.resp_body =~ "Alice"
    refute by_name.resp_body =~ "Bob"

    by_phone = get(conn, "/export/participants?phone_number=222")
    assert by_phone.resp_body =~ "Bob"
    refute by_phone.resp_body =~ "Alice"

    {_header, waitlisted} = rows(get(conn, "/export/participants?status=waitlisted"))
    assert [["Bob", _, _, "Tiny", "waitlisted" | _]] = waitlisted
  end

  test "export link preserves current filters", %{conn: conn} do
    conn
    |> visit("/workshop-participants?name=Alice")
    |> assert_has("a[download][href*='name=Alice']", text: "Export CSV")
  end

  test "returns 403 for non-staff users", %{conn: conn} do
    conn = log_in_as(conn, :attendee)

    assert get(conn, "/export/participants").status == 403
  end
end
