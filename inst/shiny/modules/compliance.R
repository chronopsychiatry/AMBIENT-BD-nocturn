compliance_ui <- function(id) {
  ns <- shiny::NS(id)
  shiny::tagList(
    shiny::uiOutput(ns("compliance_text")),
    shiny::downloadButton(
      outputId = ns("download_compliance"),
      label = NULL,
      class = "small-btn"
    ),
    shiny::div(
      style = "display: flex; gap: 0.5em;",
      shiny::actionButton(ns("keep_longest"), "Keep longest"),
      shiny::actionButton(ns("remove_selected"), "Remove selected"),
      shiny::actionButton(ns("reset_manual_filters"), "Reset manual filters", class = "delete-btn")
    ),
    DT::DTOutput(ns("compliance_table"))
  )
}

compliance_server <- function(id, common) {
  shiny::moduleServer(id, function(input, output, session) {
    compliance_table <- shiny::reactive({
      shiny::req(common$sessions(), common$session_filters())
      validate_columns(common$sessions(), c("night"))
      get_compliance_table(common)
    })

    output$compliance_text <- shiny::renderUI({
      shiny::req(compliance_table())
      if (nrow(compliance_table()) > 0) {
        shiny::HTML(
          "<p>The compliance table below lists nights where multiple sessions have been recorded.</p>",
          "<p>Click on sessions to select them and on 'Remove selected' to remove them</p>",
          "<p>Click on 'Keep longest' to keep only the longest sleep session for each night</p>"
        )
      }
    })

    output$compliance_table <- DT::renderDT({
      shiny::req(compliance_table())
      shiny::validate(
        shiny::need(nrow(compliance_table()) > 0, "There are no duplicate sessions on the same night.")
      )
      DT::datatable(
        compliance_table(),
        rownames = FALSE,
        selection = "multiple",
        options = list(
          dom = "lftip",
          pageLength = 25,
          lengthMenu = c(10, 25, 50, 100, 200),
          paging = TRUE
        )
      )
    })

    shiny::observe({
      shiny::req(compliance_table())
      if (nrow(compliance_table()) > 0) {
        shinyjs::runjs("$('#main_tabs_tables li a[data-value=\"compliance_tab\"]').css('color', 'red');")
      } else {
        shinyjs::runjs("$('#main_tabs_tables li a[data-value=\"compliance_tab\"]').css('color', '');")
      }
    })

    log_shown <- shiny::reactiveVal(FALSE)
    shiny::observe({
      show_log_once(
        condition = nrow(compliance_table()) > 0,
        log_shown = log_shown,
        log_msg = "There are nights with multiple sessions (see compliance table).",
        log_type = "warning",
        logger = common$logger
      )
    })

    shiny::observeEvent(input$keep_longest, {
      shiny::req(common$sessions(), common$session_filters())
      filters <- common$session_filters()
      filters$manual <- keep_longest(common$sessions(), return_mask = TRUE)
      common$session_filters(filters)
      common$logger |> write_log("Kept only longest session per night", type = "complete")
    })

    shiny::observeEvent(input$remove_selected, {
      shiny::req(common$sessions(), compliance_table(), common$session_filters())
      selected <- input$compliance_table_rows_selected
      if (length(selected) > 0) {
        sessions <- common$sessions()
        dup_sessions <- compliance_table()
        filters <- common$session_filters()
        if (is.null(filters$manual)) filters$manual <- rep(TRUE, nrow(sessions))
        selected_ids <- dup_sessions$id[selected]
        filters$manual[match(selected_ids, sessions$id)] <- FALSE
        common$session_filters(filters)
        common$logger |> write_log("Removed manually selected sessions", type = "complete")
      }
    })

    shiny::observeEvent(input$reset_manual_filters, {
      shiny::req(common$session_filters())
      filters <- common$session_filters()
      filters$manual <- rep(TRUE, nrow(common$session_filters()))
      common$session_filters(filters)
      common$logger |> write_log("Manual filters reset", type = "complete")
    })

    # Compliance table download handler ----
    shiny::observe({
      shiny::req(common$sessions(), common$session_filters())
      sessions <- common$sessions()
      validate_columns(sessions, "night", message = FALSE)
      output_table <- sessions |>
        apply_filters(common$session_filters()) |>
        annotate(common$annotations()) |>
        get_non_complying_sessions()
      output$download_compliance <- get_table_download_handler(
        session = session,
        common = common,
        output_table = output_table,
        output_name = "compliance"
      )
    })
  })
}

#' @importFrom rlang .data
get_compliance_table <- function(common) {
  common$sessions() |>
    apply_filters(common$session_filters()) |>
    annotate(common$annotations()) |>
    get_non_complying_sessions() |>
    make_sessions_display_table()
}

make_sessions_display_table <- function(sessions) {
  sessions |>
    dplyr::mutate(
      start = get_col(sessions, "session_start") |> format("%H:%M"),
      sleep_onset = get_col(sessions, "time_at_sleep_onset") |> format("%H:%M"),
      wakeup = get_col(sessions, "time_at_wakeup") |> format("%H:%M"),
      end = get_col(sessions, "session_end") |> format("%H:%M"),
      time_in_bed_h = if ("time_in_bed" %in% names(sessions)) round(sessions$time_in_bed / 60 / 60, 2) else NA,
      night = get_col(sessions, "night") |> format("%Y-%m-%d"),
      time_asleep_h = if ("sleep_period" %in% names(sessions)) round(sessions$sleep_period / 60 / 60, 2) else NA
    ) |>
    dplyr::select(
      dplyr::any_of(c(
        "id",
        "subject_id",
        "night",
        "start",
        "sleep_onset",
        "wakeup",
        "end",
        "time_in_bed_h",
        "time_asleep_h",
        "annotation"
      ))
    )
}
