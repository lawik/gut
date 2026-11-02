defmodule GutWeb.Router do
  use GutWeb, :router

  import Oban.Web.Router
  use AshAuthentication.Phoenix.Router

  import AshAuthentication.Plug.Helpers

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {GutWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :load_from_session
  end

  pipeline :api do
    plug :accepts, ["json"]
    plug :load_from_bearer
    plug :set_actor, :user
  end

  pipeline :badge_api do
    plug :accepts, ["json"]
  end

  pipeline :mcp do
    plug AshAuthentication.Strategy.ApiKey.Plug,
      resource: Gut.Accounts.User,
      source: :header_or_query_param,
      required?: false
  end

  scope "/", GutWeb do
    pipe_through :browser

    ash_authentication_live_session :authenticated_routes do
      # in each liveview, add one of the following at the top of the module:
      #
      # If an authenticated user must be present:
      # on_mount {GutWeb.LiveUserAuth, :live_user_required}
      #
      # If an authenticated user *may* be present:
      # on_mount {GutWeb.LiveUserAuth, :live_user_optional}
      #
      # If an authenticated user must *not* be present:
      # on_mount {GutWeb.LiveUserAuth, :live_no_user}

      live "/my-travel", MyTravelLive
      live "/my-sponsor", MySponsorLive

      live "/speakers", SpeakersLive
      live "/speakers/new", SpeakerFormLive
      live "/speakers/:id", SpeakerDetailLive
      live "/speakers/:id/edit", SpeakerFormLive

      live "/sponsors", SponsorsLive
      live "/sponsors/new", SponsorFormLive
      live "/sponsors/:id", SponsorDetailLive
      live "/sponsors/:id/edit", SponsorFormLive

      live "/workshops", WorkshopsLive
      live "/workshops/browse", WorkshopBrowseLive
      live "/workshops/status-mailing", WorkshopStatusMailingLive
      live "/workshops/new", WorkshopFormLive
      live "/workshops/:id", WorkshopDetailLive
      live "/workshops/:id/edit", WorkshopFormLive
      live "/workshops/:id/survey", WorkshopSurveyLive
      live "/workshops/:id/survey/preview", WorkshopSurveyPreviewLive
      live "/workshops/:id/survey/results", WorkshopSurveyResultsLive
      live "/workshops/:id/blasts", WorkshopBlastsLive

      live "/my-workshops", MyWorkshopsLive

      live "/surveys", SurveysLive
      live "/surveys/:id/review", SurveyReviewLive
      live "/surveys/:id/respond", SurveyRespondLive

      live "/blasts/:id", BlastLive

      live "/workshop-rooms", WorkshopRoomsLive
      live "/workshop-rooms/new", WorkshopRoomFormLive
      live "/workshop-rooms/:id/edit", WorkshopRoomFormLive

      live "/workshop-timeslots", WorkshopTimeslotsLive
      live "/workshop-timeslots/new", WorkshopTimeslotFormLive
      live "/workshop-timeslots/:id/edit", WorkshopTimeslotFormLive

      live "/workshop-participants", WorkshopParticipantsLive
      live "/workshop-participants/new", WorkshopParticipantFormLive
      live "/workshop-participants/:id", WorkshopParticipantDetailLive
      live "/workshop-participants/:id/edit", WorkshopParticipantFormLive

      live "/users", UsersLive
      live "/users/new", UserFormLive
      live "/users/:id", UserDetailLive
      live "/users/:id/edit", UserFormLive
    end
  end

  scope "/", GutWeb do
    pipe_through :browser

    get "/survey-invite/:id", EmailLinkController, :survey
    get "/blast-link/:id", EmailLinkController, :blast
    get "/browse-link", EmailLinkController, :browse
    get "/badge_login/verify/:token", BadgeVerifyController, :show
    get "/export/survey-responses/:workshop_id", CsvExportController, :survey_responses
    get "/export/speakers", CsvExportController, :speakers
    get "/export/workshops", CsvExportController, :workshops
    get "/export/participants", CsvExportController, :participants
    get "/export/sponsors", CsvExportController, :sponsors
    get "/", PageController, :home
    auth_routes AuthController, Gut.Accounts.User, path: "/auth"
    sign_out_route AuthController

    # Remove these if you'd like to use your own authentication views
    sign_in_route reset_path: "/reset",
                  auth_routes_prefix: "/auth",
                  on_mount: [{GutWeb.LiveUserAuth, :live_no_user}],
                  overrides: [GutWeb.AuthOverrides, AshAuthentication.Phoenix.Overrides.DaisyUI]

    # Remove this if you do not want to use the reset password feature
    reset_route auth_routes_prefix: "/auth",
                overrides: [GutWeb.AuthOverrides, AshAuthentication.Phoenix.Overrides.DaisyUI]

    # Remove this if you do not use the confirmation strategy
    confirm_route Gut.Accounts.User, :confirm_new_user,
      auth_routes_prefix: "/auth",
      overrides: [GutWeb.AuthOverrides, AshAuthentication.Phoenix.Overrides.DaisyUI]

    # Remove this if you do not use the magic link strategy.
    magic_sign_in_route(Gut.Accounts.User, :magic_link,
      auth_routes_prefix: "/auth",
      overrides: [GutWeb.AuthOverrides, AshAuthentication.Phoenix.Overrides.DaisyUI]
    )
  end

  # Badge hardware device login. Deliberately unauthenticated: this flow
  # logs in a *device*, never a Gut user.
  scope "/api", GutWeb do
    pipe_through :badge_api

    post "/badge_login", BadgeLoginController, :create
    get "/badge_login/:token", BadgeLoginController, :status
  end

  scope "/mcp" do
    pipe_through :mcp

    forward "/", AshAi.Mcp.Router,
      tools: [
        :list_speakers,
        :get_speaker,
        :create_speaker,
        :update_speaker,
        :destroy_speaker,
        :list_sponsors,
        :get_sponsor,
        :create_sponsor,
        :update_sponsor,
        :destroy_sponsor,
        :list_workshop_attendance,
        :get_workshop_attendance,
        :list_timeslot_attendance
      ],
      protocol_version_statement: "2024-11-05",
      otp_app: :gut
  end

  scope "/" do
    pipe_through :browser

    oban_dashboard("/oban", resolver: GutWeb.ObanResolver)
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:gut, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: GutWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  if Application.compile_env(:gut, :dev_routes) do
    import AshAdmin.Router

    scope "/admin" do
      pipe_through :browser

      ash_admin "/"
    end
  end

  if Application.compile_env(:gut, :dev_routes) do
    import Clarity.Router

    scope "/clarity" do
      pipe_through :browser

      clarity "/"
    end
  end
end
