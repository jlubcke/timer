port module Main exposing (main)

import Browser
import Html exposing (Html, button, div, footer, h1, header, main_, span, text)
import Html.Attributes exposing (attribute, class, classList, disabled, style)
import Html.Events exposing (onClick)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Task
import Time



-- PORTS (implemented in public/main.js)


{-| Play a sound cue: "start", "half", "warn", "tick", "end", "done".
-}
port cue : String -> Cmd msg


{-| Keep the screen awake while a session is running.
-}
port keepAwake : Bool -> Cmd msg


{-| Store the settings so they are back next time the app opens.
-}
port saveSettings : Encode.Value -> Cmd msg



-- SETTINGS


type alias Settings =
    { sets : Int
    , setLength : Int -- seconds
    , setRest : Int -- seconds, after each set
    , rounds : Int
    , roundRest : Int -- seconds, between rounds
    }


type Field
    = Sets
    | SetLength
    | SetRest
    | Rounds
    | RoundRest


defaultSettings : Settings
defaultSettings =
    { sets = 5
    , setLength = 60
    , setRest = 15
    , rounds = 3
    , roundRest = 60
    }


type alias Spec =
    { label : String
    , step : Int
    , min : Int
    , max : Int
    , format : Int -> String
    }


spec : Field -> Spec
spec field =
    case field of
        Sets ->
            Spec "Sets" 1 1 50 String.fromInt

        SetLength ->
            Spec "Set length" 5 5 3600 formatTime

        SetRest ->
            Spec "Rest between sets" 5 0 600 formatTime

        Rounds ->
            Spec "Rounds" 1 1 20 String.fromInt

        RoundRest ->
            Spec "Rest between rounds" 15 0 1800 formatTime


get : Field -> Settings -> Int
get field s =
    case field of
        Sets ->
            s.sets

        SetLength ->
            s.setLength

        SetRest ->
            s.setRest

        Rounds ->
            s.rounds

        RoundRest ->
            s.roundRest


set : Field -> Int -> Settings -> Settings
set field v s =
    case field of
        Sets ->
            { s | sets = v }

        SetLength ->
            { s | setLength = v }

        SetRest ->
            { s | setRest = v }

        Rounds ->
            { s | rounds = v }

        RoundRest ->
            { s | roundRest = v }



-- SESSION PLAN


type PhaseKind
    = Work
    | Rest
    | RoundBreak


type alias Phase =
    { kind : PhaseKind
    , round : Int
    , set : Int
    , start : Int -- ms from session start
    , duration : Int -- ms
    }


{-| The whole session as a flat list of phases. The rest after the last set
of a round is replaced by the round break, and nothing follows the final
set. Zero-length rests are left out.
-}
buildPhases : Settings -> List Phase
buildPhases s =
    let
        phase kind r n seconds =
            { kind = kind, round = r, set = n, start = 0, duration = seconds * 1000 }

        setPhases r n =
            phase Work r n s.setLength
                :: (if n < s.sets && s.setRest > 0 then
                        [ phase Rest r n s.setRest ]

                    else
                        []
                   )

        roundPhases r =
            List.concatMap (setPhases r) (List.range 1 s.sets)
                ++ (if r < s.rounds && s.roundRest > 0 then
                        [ phase RoundBreak r s.sets s.roundRest ]

                    else
                        []
                   )

        withStart p ( t, acc ) =
            ( t + p.duration, { p | start = t } :: acc )
    in
    List.concatMap roundPhases (List.range 1 s.rounds)
        |> List.foldl withStart ( 0, [] )
        |> Tuple.second
        |> List.reverse


totalMs : List Phase -> Int
totalMs phases =
    List.foldl (\p acc -> acc + p.duration) 0 phases


{-| When each sound plays, in ms from session start. For every set: a start
cue, a halfway cue (sets longer than 10 s), then five beeps marking the last
seconds — four ticks and a final longer tone at 0. Rests longer than 10 s
get a warning 10 s before they end.
-}
cueSchedule : List Phase -> List ( Int, String )
cueSchedule phases =
    let
        total =
            totalMs phases

        forPhase p =
            if p.kind /= Work then
                if p.duration > 10000 then
                    [ ( p.start + p.duration - 10000, "warn" ) ]

                else
                    []

            else
                let
                    end =
                        p.start + p.duration

                    half =
                        if p.duration > 10000 then
                            [ ( p.start + p.duration // 2, "half" ) ]

                        else
                            []

                    ticks =
                        List.range 1 4
                            |> List.map (\k -> end - k * 1000)
                            |> List.filter (\t -> t > p.start)
                            |> List.map (\t -> ( t, "tick" ))

                    final =
                        if end >= total then
                            "done"

                        else
                            "end"
                in
                ( p.start, "start" ) :: half ++ ticks ++ [ ( end, final ) ]
    in
    List.concatMap forPhase phases
        |> List.sortBy Tuple.first



-- MODEL


type alias Run =
    { phases : List Phase
    , cues : List ( Int, String )
    , total : Int
    , elapsed : Int -- ms
    , lastTick : Maybe Int -- posix ms of the previous tick; Nothing after start/resume
    , paused : Bool
    }


type Screen
    = Setup
    | Running Run


type alias Model =
    { settings : Settings
    , screen : Screen
    }


{-| Flags are the settings saved last time (or null on first use).
-}
init : Decode.Value -> ( Model, Cmd Msg )
init flags =
    ( { settings = Decode.decodeValue settingsDecoder flags |> Result.withDefault defaultSettings
      , screen = Setup
      }
    , Cmd.none
    )


{-| Missing or out-of-range values fall back to the default / nearest limit,
so an old or damaged save never breaks the app.
-}
settingsDecoder : Decoder Settings
settingsDecoder =
    let
        fieldOr field name =
            Decode.oneOf [ Decode.field name Decode.int, Decode.succeed (get field defaultSettings) ]
                |> Decode.map (clamp (spec field).min (spec field).max)
    in
    Decode.map5 Settings
        (fieldOr Sets "sets")
        (fieldOr SetLength "setLength")
        (fieldOr SetRest "setRest")
        (fieldOr Rounds "rounds")
        (fieldOr RoundRest "roundRest")


encodeSettings : Settings -> Encode.Value
encodeSettings s =
    Encode.object
        [ ( "sets", Encode.int s.sets )
        , ( "setLength", Encode.int s.setLength )
        , ( "setRest", Encode.int s.setRest )
        , ( "rounds", Encode.int s.rounds )
        , ( "roundRest", Encode.int s.roundRest )
        ]


newRun : Settings -> Run
newRun s =
    let
        phases =
            buildPhases s
    in
    { phases = phases
    , cues = cueSchedule phases
    , total = totalMs phases
    , elapsed = 0
    , lastTick = Nothing
    , paused = False
    }


{-| The phase being played and the one after it. Nothing when finished.
-}
current : Run -> Maybe ( Phase, Maybe Phase )
current run =
    let
        go list =
            case list of
                p :: rest ->
                    if run.elapsed < p.start + p.duration then
                        Just ( p, List.head rest )

                    else
                        go rest

                [] ->
                    Nothing
    in
    go run.phases


isFinished : Run -> Bool
isFinished run =
    run.elapsed >= run.total



-- UPDATE


type Msg
    = Adjust Field Int
    | Start
    | TogglePause
    | Stop
    | Tick Time.Posix


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case ( msg, model.screen ) of
        ( Adjust field direction, Setup ) ->
            let
                sp =
                    spec field

                v =
                    get field model.settings + direction * sp.step |> clamp sp.min sp.max

                settings =
                    set field v model.settings
            in
            ( { model | settings = settings }, saveSettings (encodeSettings settings) )

        ( Start, Setup ) ->
            -- Played straight from the tap, which is also what unlocks audio on iOS.
            ( { model | screen = Running (newRun model.settings) }
            , Cmd.batch [ cue "start", keepAwake True, tickNow ]
            )

        ( TogglePause, Running run ) ->
            ( { model | screen = Running { run | paused = not run.paused, lastTick = Nothing } }
            , if run.paused then
                tickNow

              else
                Cmd.none
            )

        ( Stop, Running _ ) ->
            ( { model | screen = Setup }, keepAwake False )

        ( Tick now, Running run ) ->
            let
                ( next, cmd ) =
                    advance (Time.posixToMillis now) run
            in
            ( { model | screen = Running next }, cmd )

        _ ->
            ( model, Cmd.none )


{-| Record the current time right away on start/resume, so the clock doesn't
lose the time until the first scheduled tick.
-}
tickNow : Cmd Msg
tickNow =
    Task.perform Tick Time.now


{-| Move the clock forward by the real time since the last tick, and play the
cue that came due. If several came due at once (the app was in the
background), only the latest is played.
-}
advance : Int -> Run -> ( Run, Cmd Msg )
advance now run =
    case run.lastTick of
        Nothing ->
            ( { run | lastTick = Just now }, Cmd.none )

        Just prev ->
            let
                elapsed =
                    min run.total (run.elapsed + max 0 (now - prev))

                due =
                    run.cues
                        |> List.filter (\( t, _ ) -> t > run.elapsed && t <= elapsed)
                        |> List.map Tuple.second
                        |> List.reverse
                        |> List.head

                next =
                    { run | elapsed = elapsed, lastTick = Just now }
            in
            ( next
            , Cmd.batch
                [ due |> Maybe.map cue |> Maybe.withDefault Cmd.none
                , if isFinished next then
                    keepAwake False

                  else
                    Cmd.none
                ]
            )



-- SUBSCRIPTIONS


subscriptions : Model -> Sub Msg
subscriptions model =
    case model.screen of
        Running run ->
            if run.paused || isFinished run then
                Sub.none

            else
                Time.every 100 Tick

        Setup ->
            Sub.none



-- VIEW


formatTime : Int -> String
formatTime secs =
    String.fromInt (secs // 60) ++ ":" ++ String.padLeft 2 '0' (String.fromInt (modBy 60 secs))


{-| Milliseconds to whole seconds, rounding up so a phase shows 1:00 at its
start and 0:01 in its last second.
-}
ceilSeconds : Int -> Int
ceilSeconds ms =
    (ms + 999) // 1000


view : Model -> Html Msg
view model =
    case model.screen of
        Setup ->
            viewSetup model.settings

        Running run ->
            case current run of
                Just ( phase, next ) ->
                    viewRunning model.settings run phase next

                Nothing ->
                    viewDone run


viewSetup : Settings -> Html Msg
viewSetup s =
    div [ class "screen setup" ]
        [ header [] [ h1 [] [ text "Practice timer" ] ]
        , main_ [ class "rows" ]
            (List.map (viewRow s) [ Sets, SetLength, SetRest, Rounds, RoundRest ])
        , footer []
            [ div [ class "total" ]
                [ span [ class "muted" ] [ text "Total" ]
                , span [ class "total-time" ] [ text (formatTime (totalMs (buildPhases s) // 1000)) ]
                ]
            , button [ class "start", onClick Start ] [ text "Start" ]
            ]
        ]


viewRow : Settings -> Field -> Html Msg
viewRow s field =
    let
        sp =
            spec field

        v =
            get field s
    in
    div [ class "row" ]
        [ span [ class "label" ] [ text sp.label ]
        , div [ class "stepper" ]
            [ button
                [ class "step"
                , onClick (Adjust field -1)
                , disabled (v <= sp.min)
                , attribute "aria-label" ("Decrease " ++ sp.label)
                ]
                [ text "−" ]
            , span [ class "value" ] [ text (sp.format v) ]
            , button
                [ class "step"
                , onClick (Adjust field 1)
                , disabled (v >= sp.max)
                , attribute "aria-label" ("Increase " ++ sp.label)
                ]
                [ text "+" ]
            ]
        ]


viewRunning : Settings -> Run -> Phase -> Maybe Phase -> Html Msg
viewRunning s run phase next =
    let
        inPhase =
            run.elapsed - phase.start

        progress =
            100 * toFloat inPhase / toFloat phase.duration

        ( label, phaseClass ) =
            case phase.kind of
                Work ->
                    ( "WORK", "phase-work" )

                Rest ->
                    ( "REST", "phase-rest" )

                RoundBreak ->
                    ( "ROUND BREAK", "phase-rest" )
    in
    div [ class "screen running", class phaseClass, classList [ ( "paused", run.paused ) ] ]
        [ header []
            [ div [ class "counters" ]
                [ span [] [ text ("Round " ++ String.fromInt phase.round ++ " / " ++ String.fromInt s.rounds) ]
                , span [] [ text ("Set " ++ String.fromInt phase.set ++ " / " ++ String.fromInt s.sets) ]
                ]
            ]
        , main_ [ class "clock" ]
            [ div [ class "phase" ]
                [ text
                    (if run.paused then
                        "PAUSED"

                     else
                        label
                    )
                ]
            , div [ class "time" ] [ text (formatTime (ceilSeconds (phase.duration - inPhase))) ]
            , div [ class "progress" ] [ div [ class "bar", style "width" (String.fromFloat progress ++ "%") ] [] ]
            , div [ class "next muted" ] [ text (describeNext phase next) ]
            , div [ class "remaining muted" ] [ text ("Total left " ++ formatTime (ceilSeconds (run.total - run.elapsed))) ]
            ]
        , footer [ class "controls" ]
            [ button [ class "secondary", onClick TogglePause ]
                [ text
                    (if run.paused then
                        "Resume"

                     else
                        "Pause"
                    )
                ]
            , button [ class "stop", onClick Stop ] [ text "Stop" ]
            ]
        ]


describeNext : Phase -> Maybe Phase -> String
describeNext phase next =
    case next of
        Nothing ->
            "Last set"

        Just n ->
            case n.kind of
                Work ->
                    if n.round /= phase.round then
                        "Next: round " ++ String.fromInt n.round ++ ", set 1"

                    else
                        "Next: set " ++ String.fromInt n.set

                Rest ->
                    "Next: rest " ++ formatTime (n.duration // 1000)

                RoundBreak ->
                    "Next: round break " ++ formatTime (n.duration // 1000)


viewDone : Run -> Html Msg
viewDone run =
    div [ class "screen running phase-done" ]
        [ header [] []
        , main_ [ class "clock" ]
            [ div [ class "phase" ] [ text "DONE" ]
            , div [ class "time" ] [ text (formatTime (run.total // 1000)) ]
            , div [ class "next muted" ] [ text "Well practised!" ]
            ]
        , footer [ class "controls" ]
            [ button [ class "start", onClick Stop ] [ text "Back" ] ]
        ]



-- MAIN


main : Program Decode.Value Model Msg
main =
    Browser.element
        { init = init
        , update = update
        , view = view
        , subscriptions = subscriptions
        }
