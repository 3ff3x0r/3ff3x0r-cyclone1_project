// The two clocks come from the same PLL. Every transfer is register to
// register and uses the normal related-clock setup and hold checks.
module cpu_clock_bridge (
    input  wire       clk_sys,
    input  wire       clk_cpu,
    input  wire       rst_n,
    input  wire       run,
    input  wire       advance,
    input  wire       phase_pos,
    input  wire       int_n,
    input  wire       nmi_n,
    input  wire [7:0] data_in,
    output wire       phase_ready,
    output wire       phase_pending,
    output reg  [1:0] im_mode,
    output reg [15:0] addr,
    output reg  [7:0] data_out,
    output reg        m1_n,
    output reg        mreq_n,
    output reg        iorq_n,
    output reg        rd_n,
    output reg        wr_n,
    output reg        rfsh_n,
    output reg        early_read,
    output reg        strobed_memory,
    output reg        strobed_read,
    output reg        strobed_write,
    output reg        strobed_io,
    output reg        nextreg_z80n_we,
    output reg  [7:0] nextreg_z80n_reg,
    output reg  [7:0] nextreg_z80n_val
);
    localparam [5:0] BUS_INACTIVE = 6'b111111;
    localparam [36:0] BUS_RESET = {2'b00, 24'b0, BUS_INACTIVE, 5'b0};
    localparam        IDLE = 1'b0, EXECUTE = 1'b1;

    reg request_id, accepted_id, published_id;
    reg request_reset, request_pos, request_int_n, request_nmi_n;
    reg [7:0] request_data;
    reg was_running, reset_owed;
    wire busy = request_id != accepted_id;
    wire reset_requested = reset_owed || (was_running && !run);
    assign phase_pending = busy || reset_requested;
    assign phase_ready = run && !phase_pending;

    wire [1:0] cpu_im_mode;
    wire [15:0] cpu_addr;
    wire [7:0] cpu_data_out;
    wire cpu_m1_n, cpu_mreq_n, cpu_iorq_n, cpu_rd_n, cpu_wr_n, cpu_rfsh_n, cpu_read_on_neg;
    wire cpu_nr_tog;
    wire [7:0] cpu_nr_addr, cpu_nr_data;
    reg  nr_tog_prev;
    // Decode stable T80 strobes directly on the clk_sys capture edge.
    wire cpu_memory = !cpu_mreq_n && cpu_rfsh_n;
    wire cpu_read = cpu_memory && !cpu_rd_n;
    wire cpu_write = cpu_memory && !cpu_wr_n;
    wire cpu_io = !cpu_iorq_n && cpu_m1_n && (!cpu_rd_n || !cpu_wr_n);
    // Publish the early read decode with the address so that MMU traps
    // need no raw strobe qualification on the request clock.
    wire cpu_early_read = cpu_read_on_neg && cpu_rfsh_n && cpu_wr_n &&
                          !cpu_read && !cpu_io;
    wire [36:0] cpu_bus = {cpu_im_mode, cpu_addr, cpu_data_out, cpu_m1_n, cpu_mreq_n,
                           cpu_iorq_n, cpu_rd_n, cpu_wr_n, cpu_rfsh_n, cpu_early_read,
                           cpu_memory, cpu_read, cpu_write, cpu_io};
    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) begin
            request_id <= 1'b0;
            accepted_id <= 1'b0;
            request_reset <= 1'b0;
            request_pos <= 1'b0;
            request_int_n <= 1'b1;
            request_nmi_n <= 1'b1;
            request_data <= 8'hff;
            was_running <= 1'b0;
            reset_owed <= 1'b0;
            {im_mode, addr, data_out, m1_n, mreq_n, iorq_n, rd_n, wr_n, rfsh_n, early_read,
             strobed_memory, strobed_read, strobed_write, strobed_io} <= BUS_RESET;
            nr_tog_prev      <= 1'b0;
            nextreg_z80n_we  <= 1'b0;
            nextreg_z80n_reg <= 8'd0;
            nextreg_z80n_val <= 8'd0;
        end else begin
            nextreg_z80n_we <= 1'b0;
            was_running <= run;
            if (reset_requested) begin
                // A warm reset can be shorter than a CPU clock. Queue it
                // behind the accepted phase and discard that phase's bus.
                reset_owed <= busy;
                if (!busy) begin
                    request_id <= !request_id;
                    request_reset <= 1'b1;
                end
            end else if (phase_ready && advance) begin
                request_id <= !request_id;
            end

            // Track payload while the mailbox is empty. The request edge
            // captures its final value and makes the mailbox busy.
            if (phase_ready) begin
                request_reset <= 1'b0;
                request_pos <= phase_pos;
                request_int_n <= int_n;
                request_nmi_n <= nmi_n;
                request_data <= data_in;
            end

            if (published_id != accepted_id)
                accepted_id <= published_id;
            if (!run || reset_requested) begin
                {im_mode, addr, data_out, m1_n, mreq_n, iorq_n, rd_n, wr_n, rfsh_n, early_read,
                 strobed_memory, strobed_read, strobed_write, strobed_io} <= BUS_RESET;
                nr_tog_prev <= 1'b0;
            end else if (published_id != accepted_id) begin
                {im_mode, addr, data_out, m1_n, mreq_n, iorq_n, rd_n, wr_n, rfsh_n, early_read,
                 strobed_memory, strobed_read, strobed_write, strobed_io} <= cpu_bus;
                if (cpu_nr_tog != nr_tog_prev) begin
                    nr_tog_prev      <= cpu_nr_tog;
                    nextreg_z80n_we  <= 1'b1;
                    nextreg_z80n_reg <= cpu_nr_addr;
                    nextreg_z80n_val <= cpu_nr_data;
                end
            end
        end
    end

    reg stage;
    reg captured_id, pos_phase, cpu_int_n, cpu_nmi_n, cpu_reset_n;
    reg [7:0] cpu_data_in;
    wire cpu_ce_p = (stage == EXECUTE) && cpu_reset_n && pos_phase;
    wire cpu_ce_n = (stage == EXECUTE) && cpu_reset_n && !pos_phase;

    always @(posedge clk_cpu or negedge rst_n) begin
        if (!rst_n) begin
            stage <= IDLE;
            captured_id <= 1'b0;
            published_id <= 1'b0;
            pos_phase <= 1'b0;
            cpu_int_n <= 1'b1;
            cpu_nmi_n <= 1'b1;
            cpu_reset_n <= 1'b0;
            cpu_data_in <= 8'hff;
        end else begin
            if (stage == IDLE) begin
                if (request_id != published_id) begin
                    captured_id <= request_id;
                    pos_phase <= request_pos;
                    cpu_int_n <= request_int_n;
                    cpu_nmi_n <= request_nmi_n;
                    // A reset token holds T80 in reset until the ingress
                    // register takes the first phase after restart.
                    cpu_reset_n <= !request_reset;
                    cpu_data_in <= request_data;
                    stage <= EXECUTE;
                end
            end else begin
                // T80pa updates its registered bus outputs on this clk_cpu edge;
                // clk_sys captures them on the following clk_sys edge (11.64 ns later).
                published_id <= captured_id;
                stage <= IDLE;
            end
        end
    end

    spectrum_cpu cpu (
        .clk_sys(clk_cpu), .reset_n(cpu_reset_n), .ce_p(cpu_ce_p), .ce_n(cpu_ce_n),
        .int_n(cpu_int_n), .nmi_n(cpu_nmi_n), .m1_n(cpu_m1_n), .mreq_n(cpu_mreq_n),
        .iorq_n(cpu_iorq_n), .rd_n(cpu_rd_n), .wr_n(cpu_wr_n), .rfsh_n(cpu_rfsh_n),
        .im_mode(cpu_im_mode), .addr(cpu_addr), .data_in(cpu_data_in),
        .data_out(cpu_data_out), .read_on_neg(cpu_read_on_neg),
        .nextreg_tog(cpu_nr_tog), .nextreg_addr(cpu_nr_addr), .nextreg_data(cpu_nr_data)
    );
endmodule
