defmodule GutWeb.WorkshopDetailTest do
  use GutWeb.FeatureCase

  @system_actor Gut.system_actor("test")

  setup do
    room = generate(workshop_room(name: "Big Room", limit: 30))
    slot = generate(workshop_timeslot(name: "Morning Session"))

    workshop =
      generate(
        workshop(
          name: "LiveView Deep Dive",
          limit: 20,
          workshop_room_id: room.id,
          workshop_timeslot_id: slot.id
        )
      )

    %{workshop: workshop}
  end

  defp register(workshop, name) do
    participant = generate(workshop_participant(name: name))

    {:ok, participation} =
      Gut.Conference.register_for_workshop(
        %{workshop_id: workshop.id, workshop_participant_id: participant.id},
        actor: @system_actor
      )

    participation
  end

  test "staff can remove a single participant from the workshop", %{
    conn: conn,
    workshop: workshop
  } do
    removed = register(workshop, "Removed Rita")
    kept = register(workshop, "Kept Kim")

    conn
    |> visit("/workshops/#{workshop.id}")
    |> assert_has("li", text: "Removed Rita")
    |> assert_has("li", text: "Kept Kim")
    |> assert_has("span", text: "2/20")
    |> click_button("li:has(a[href$='#{removed.workshop_participant_id}']) button", "Remove")
    |> assert_has("#flash-info", text: "Participant removed from the workshop.")
    |> refute_has("li", text: "Removed Rita")
    |> assert_has("li", text: "Kept Kim")
    |> assert_has("span", text: "1/20")

    remaining = Gut.Conference.list_workshop_participations!(actor: @system_actor)
    assert Enum.map(remaining, & &1.id) == [kept.id]

    # The participant record itself survives, only the registration is gone.
    assert {:ok, _} =
             Gut.Conference.get_workshop_participant(removed.workshop_participant_id,
               actor: @system_actor
             )
  end

  test "attendees cannot open the staff workshop view", %{conn: conn, workshop: workshop} do
    conn
    |> log_in_as(:attendee)
    |> visit("/workshops/#{workshop.id}")
    |> refute_has("button", text: "Remove")
  end
end
