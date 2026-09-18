defmodule GutWeb.CsvExportController do
  use GutWeb, :controller

  require Ash.Query
  require Ash.Expr

  @speaker_text_filters ~w(full_name first_name last_name)
  @speaker_atom_filters %{"confirmed_with_hotel" => ~w(unconfirmed confirmed changed)}
  @speaker_boolean_filters ~w(agreed)

  @sponsor_boolean_filters ~w(responded interested confirmed logos_received announced not_happening)
  @sponsor_status_values ~w(cold warm ok dismissed)
  @sponsor_text_filters ~w(name outreach sponsorship_level)

  @workshop_text_filters ~w(name)

  @participation_status_values ~w(registered waitlisted)

  def speakers(conn, params) do
    with {:ok, user} <- require_staff(conn) do
      query =
        Ash.Query.for_read(Gut.Conference.Speaker, :read)
        |> Ash.Query.load([:agreed, :role])
        |> apply_text_filters(params, @speaker_text_filters)
        |> apply_atom_filters(params, @speaker_atom_filters)
        |> apply_boolean_filters(params, @speaker_boolean_filters)
        |> apply_sort(params)

      {:ok, records} = Ash.read(query, actor: user, page: false)

      headers = [
        "Full Name",
        "First Name",
        "Last Name",
        "Agreed",
        "Role",
        "Arrival Date",
        "Arrival Time",
        "Leaving Date",
        "Leaving Time",
        "Hotel Stay Start",
        "Hotel Stay End",
        "Hotel Covered Start",
        "Hotel Covered End",
        "Room Number",
        "Hotel Status",
        "Sharing With",
        "Wants Early Check-in",
        "Double Bed",
        "Special Requests",
        "Notes"
      ]

      rows =
        Enum.map(records, fn s ->
          [
            s.full_name,
            s.first_name,
            s.last_name,
            s.agreed,
            s.role,
            s.arrival_date,
            s.arrival_time,
            s.leaving_date,
            s.leaving_time,
            s.hotel_stay_start_date,
            s.hotel_stay_end_date,
            s.hotel_covered_start_date,
            s.hotel_covered_end_date,
            s.room_number,
            s.confirmed_with_hotel,
            s.sharing_with,
            s.wants_early_checkin,
            s.double_bed,
            s.special_requests,
            s.notes
          ]
        end)

      send_csv(conn, "speakers.csv", headers, rows)
    else
      {:error, conn} -> conn
    end
  end

  def workshops(conn, params) do
    with {:ok, user} <- require_staff(conn) do
      query =
        Gut.Conference.Workshop
        |> Ash.Query.for_read(:read)
        |> Ash.Query.load([
          :workshop_room,
          :workshop_timeslot,
          :registration_count,
          :waitlist_count
        ])
        |> apply_text_filters(params, @workshop_text_filters)
        |> apply_sort(params)

      {:ok, records} = Ash.read(query, actor: user, page: false)

      headers = [
        "Name",
        "Description",
        "Limit",
        "Registered",
        "Waitlisted",
        "Room",
        "Timeslot"
      ]

      rows =
        Enum.map(records, fn w ->
          [
            w.name,
            w.description,
            w.limit,
            w.registration_count,
            w.waitlist_count,
            if(Ash.Resource.loaded?(w, :workshop_room) && w.workshop_room,
              do: w.workshop_room.name
            ),
            if(Ash.Resource.loaded?(w, :workshop_timeslot) && w.workshop_timeslot,
              do: w.workshop_timeslot.name
            )
          ]
        end)

      send_csv(conn, "workshops.csv", headers, rows)
    else
      {:error, conn} -> conn
    end
  end

  def sponsors(conn, params) do
    with {:ok, user} <- require_staff(conn) do
      query =
        Ash.Query.for_read(Gut.Conference.Sponsor, :read)
        |> apply_text_filters(params, @sponsor_text_filters)
        |> apply_boolean_filters(params, @sponsor_boolean_filters)
        |> apply_sponsor_status(params)
        |> apply_sort(params)

      {:ok, records} = Ash.read(query, actor: user, page: false)

      headers = [
        "Name",
        "Status",
        "Outreach",
        "Responded",
        "Interested",
        "Confirmed",
        "Sponsorship Level",
        "Amount (EUR)",
        "Likelihood",
        "Logos Received",
        "Announced",
        "Not Happening"
      ]

      rows =
        Enum.map(records, fn s ->
          [
            s.name,
            s.status,
            s.outreach,
            s.responded,
            s.interested,
            s.confirmed,
            s.sponsorship_level,
            s.amount_eur,
            s.likelihood,
            s.logos_received,
            s.announced,
            s.not_happening
          ]
        end)

      send_csv(conn, "sponsors.csv", headers, rows)
    else
      {:error, conn} -> conn
    end
  end

  # One row per workshop participation, so a participant attending four
  # workshops appears four times and one with no registrations not at all.
  def participants(conn, params) do
    with {:ok, user} <- require_staff(conn) do
      query =
        Gut.Conference.WorkshopParticipation
        |> Ash.Query.for_read(:read)
        |> Ash.Query.load(
          workshop_participant: [:user],
          workshop: [:workshop_room, :workshop_timeslot]
        )
        |> apply_participant_text_filters(params, ~w(name phone_number))
        |> apply_participation_status(params)

      {:ok, records} = Ash.read(query, actor: user, page: false)

      headers = [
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

      rows =
        records
        |> Enum.sort_by(&participation_sort_key/1)
        |> Enum.map(fn p ->
          participant = p.workshop_participant
          workshop = p.workshop
          timeslot = workshop.workshop_timeslot

          [
            participant.name,
            participant.user && participant.user.email,
            participant.phone_number,
            workshop.name,
            p.status,
            workshop.workshop_room && workshop.workshop_room.name,
            timeslot && timeslot.name,
            timeslot && Calendar.strftime(timeslot.start, "%Y-%m-%d %H:%M UTC"),
            Calendar.strftime(p.inserted_at, "%Y-%m-%d %H:%M UTC")
          ]
        end)

      send_csv(conn, "participants.csv", headers, rows)
    else
      {:error, conn} -> conn
    end
  end

  defp participation_sort_key(p) do
    timeslot = p.workshop.workshop_timeslot

    {String.downcase(p.workshop_participant.name),
     if(timeslot, do: DateTime.to_unix(timeslot.start), else: 0), p.workshop.name}
  end

  def survey_responses(conn, %{"workshop_id" => workshop_id}) do
    with {:ok, user, workshop} <- require_organizer(conn, workshop_id) do
      survey =
        Gut.Conference.Survey
        |> Ash.Query.filter(workshop_id == ^workshop.id)
        |> Ash.Query.load(questions: [])
        |> Ash.read_one!(actor: user)

      if survey do
        responses =
          Gut.Conference.SurveyResponse
          |> Ash.Query.filter(survey_id == ^survey.id)
          |> Ash.Query.load(:answers)
          |> Ash.Query.sort(inserted_at: :asc)
          |> Ash.read!(actor: user)

        names =
          Gut.Conference.WorkshopParticipation
          |> Ash.Query.filter(workshop_id == ^workshop.id)
          |> Ash.Query.load(:workshop_participant)
          |> Ash.read!(actor: Gut.public_actor())
          |> Map.new(fn participation ->
            {participation.workshop_participant.user_id, participation.workshop_participant.name}
          end)

        headers = ["Attendee"] ++ Enum.map(survey.questions, & &1.prompt) ++ ["Submitted At"]

        rows =
          Enum.map(responses, fn response ->
            answers =
              Enum.map(survey.questions, fn question ->
                case Enum.find(response.answers, &(&1.survey_question_id == question.id)) do
                  nil -> nil
                  answer -> answer.value
                end
              end)

            [names[response.user_id] || "Unknown"] ++
              answers ++ [Calendar.strftime(response.inserted_at, "%Y-%m-%d %H:%M UTC")]
          end)

        send_csv(conn, "survey-responses.csv", headers, rows)
      else
        conn |> put_status(:not_found) |> text("No survey for this workshop") |> halt()
      end
    else
      {:error, conn} -> conn
    end
  end

  # Filter helpers

  defp apply_text_filters(query, params, fields) do
    Enum.reduce(fields, query, fn field, q ->
      case Map.get(params, field) do
        value when is_binary(value) and value != "" ->
          Ash.Query.filter(
            q,
            contains(type(^Ash.Expr.ref(String.to_existing_atom(field)), :ci_string), ^value)
          )

        _ ->
          q
      end
    end)
  end

  defp apply_boolean_filters(query, params, fields) do
    Enum.reduce(fields, query, fn field, q ->
      case Map.get(params, field) do
        "true" ->
          Ash.Query.filter(q, ^Ash.Expr.ref(String.to_existing_atom(field)) == true)

        "false" ->
          Ash.Query.filter(q, ^Ash.Expr.ref(String.to_existing_atom(field)) == false)

        _ ->
          q
      end
    end)
  end

  defp apply_atom_filters(query, params, filter_map) do
    Enum.reduce(filter_map, query, fn {field, valid_values}, q ->
      value = Map.get(params, field)

      if is_binary(value) and value in valid_values do
        Ash.Query.filter(
          q,
          ^Ash.Expr.ref(String.to_existing_atom(field)) == ^String.to_existing_atom(value)
        )
      else
        q
      end
    end)
  end

  defp apply_sponsor_status(query, params) do
    case Map.get(params, "status") do
      value when value in @sponsor_status_values ->
        Ash.Query.filter(query, status == ^String.to_existing_atom(value))

      _ ->
        query
    end
  end

  defp apply_participant_text_filters(query, params, fields) do
    Enum.reduce(fields, query, fn field, q ->
      case Map.get(params, field) do
        value when is_binary(value) and value != "" ->
          ref = Ash.Expr.ref([:workshop_participant], String.to_existing_atom(field))
          Ash.Query.filter(q, contains(type(^ref, :ci_string), ^value))

        _ ->
          q
      end
    end)
  end

  defp apply_participation_status(query, params) do
    case Map.get(params, "status") do
      value when value in @participation_status_values ->
        Ash.Query.filter(query, status == ^String.to_existing_atom(value))

      _ ->
        query
    end
  end

  defp apply_sort(query, params) do
    case parse_sort(Map.get(params, "sort")) do
      [] -> query
      sort_list -> Ash.Query.sort(query, sort_list)
    end
  end

  defp parse_sort(nil), do: []
  defp parse_sort(""), do: []

  defp parse_sort(sort_string) do
    sort_string
    |> String.split(",")
    |> Enum.filter(&(&1 != ""))
    |> Enum.map(fn
      "-" <> field -> {String.to_existing_atom(field), :desc}
      field -> {String.to_existing_atom(field), :asc}
    end)
  end

  # Auth

  defp require_staff(conn) do
    case conn.assigns[:current_user] do
      %{role: :staff} = user -> {:ok, user}
      _ -> {:error, conn |> put_status(:forbidden) |> text("Forbidden") |> halt()}
    end
  end

  defp require_organizer(conn, workshop_id) do
    with %{} = user <- conn.assigns[:current_user],
         {:ok, workshop} <-
           Gut.Conference.get_workshop(workshop_id,
             load: [:speakers],
             actor: Gut.public_actor()
           ),
         true <- user.role == :staff or Enum.any?(workshop.speakers, &(&1.user_id == user.id)) do
      {:ok, user, workshop}
    else
      _ -> {:error, conn |> put_status(:forbidden) |> text("Forbidden") |> halt()}
    end
  end

  # CSV encoding
  #
  # Tuned for opening directly in Excel with a European locale: fields are
  # separated by semicolons (Excel's list separator when the decimal
  # separator is a comma) and the file starts with a UTF-8 byte order mark so
  # non-ASCII names are decoded correctly. Fields containing the separator
  # or quotes are quoted per RFC 4180. CSV has no escape for line breaks (a
  # quoted field can span lines, but Excel's Text Import Wizard mishandles
  # that), so line breaks inside a field are flattened to a single space.

  @separator ";"
  @utf8_bom "\uFEFF"

  defp send_csv(conn, filename, headers, rows) do
    csv_data =
      [encode_csv_row(headers) | Enum.map(rows, &encode_csv_row/1)]
      |> Enum.join("\r\n")

    conn
    |> put_resp_content_type("text/csv")
    |> put_resp_header("content-disposition", ~s(attachment; filename="#{filename}"))
    |> send_resp(200, @utf8_bom <> csv_data)
  end

  defp encode_csv_row(values) do
    values
    |> Enum.map(&encode_csv_field/1)
    |> Enum.join(@separator)
  end

  defp encode_csv_field(nil), do: ""
  defp encode_csv_field(true), do: "true"
  defp encode_csv_field(false), do: "false"

  defp encode_csv_field(value) when is_atom(value), do: Atom.to_string(value)

  defp encode_csv_field(value) do
    str = value |> to_string() |> flatten_line_breaks()

    if String.contains?(str, [@separator, "\""]) do
      "\"" <> String.replace(str, "\"", "\"\"") <> "\""
    else
      str
    end
  end

  defp flatten_line_breaks(str) do
    str
    |> String.replace(~r/[ \t]*(\r\n|\r|\n)+[ \t]*/, " ")
    |> String.trim()
  end
end
