`timescale 1ns/1ps

module boot_bus_adapter_tb;
    reg clk_sys = 1'b0;
    always #5 clk_sys = ~clk_sys;

    reg        rst_n = 1'b0;
    reg        boot_overlay = 1'b1;
    reg        mem_ready = 1'b1;
    reg        boot_bus_req = 1'b0;
    reg        boot_bus_io = 1'b0;
    reg        boot_bus_we = 1'b0;
    reg [15:0] boot_bus_addr = 16'h0000;
    reg [7:0]  boot_bus_wdata = 8'h00;
    wire       boot_bus_ready;
    wire [7:0] boot_bus_rdata;

    reg        loader_regs_ready = 1'b0;
    reg [7:0]  loader_regs_rdata = 8'hc3;
    reg        epcs_ready = 1'b0;
    reg [7:0]  epcs_rdata = 8'h1d;
    reg        spi_bridge_ready = 1'b0;
    reg [7:0]  spi_bridge_rdata = 8'h5a;
    integer port_number;

    wire        boot_mem_req;
    wire        boot_mem_accept;
    wire [21:0] boot_mem_addr;
    wire        boot_mem_we;
    wire [7:0]  boot_mem_wdata;
    reg         boot_mem_rvalid = 1'b0;
    reg  [7:0]  boot_mem_rdata = 8'h00;

    boot_bus_adapter dut (
        .clk_sys(clk_sys), .rst_n(rst_n),
        .boot_overlay(boot_overlay), .mem_ready(mem_ready),
        .boot_bus_req(boot_bus_req), .boot_bus_io(boot_bus_io),
        .boot_bus_we(boot_bus_we), .boot_bus_addr(boot_bus_addr),
        .boot_bus_wdata(boot_bus_wdata),
        .boot_bus_ready(boot_bus_ready), .boot_bus_rdata(boot_bus_rdata),
        .loader_regs_ready(loader_regs_ready), .loader_regs_rdata(loader_regs_rdata),
        .epcs_ready(epcs_ready), .epcs_rdata(epcs_rdata),
        .spi_bridge_ready(spi_bridge_ready), .spi_bridge_rdata(spi_bridge_rdata),
        .uart_rdata(8'hff),
        .boot_mem_req(boot_mem_req), .boot_mem_accept(boot_mem_accept),
        .boot_mem_addr(boot_mem_addr), .boot_mem_we(boot_mem_we),
        .boot_mem_wdata(boot_mem_wdata),
        .boot_mem_rvalid(boot_mem_rvalid), .boot_mem_rdata(boot_mem_rdata)
    );

    reg [21:0] last_addr = 22'd0;
    reg [7:0]  last_wdata = 8'd0;
    assign boot_mem_accept = boot_mem_req;

    always @(posedge clk_sys) begin
        boot_mem_rvalid <= 1'b0;
        if (boot_mem_req && boot_mem_accept) begin
            last_addr <= boot_mem_addr;
            if (boot_mem_we)
                last_wdata <= boot_mem_wdata;
            else begin
                boot_mem_rvalid <= 1'b1;
                boot_mem_rdata  <= boot_mem_addr[7:0] ^ 8'h3c;
            end
        end
    end

    task tick;
        begin
            @(posedge clk_sys);
            #1;
        end
    endtask

    initial begin
        tick; tick;
        rst_n = 1'b1;
        tick;

        // 1. Boot ROM read at 0000 (expects default 76h on next cycle)
        boot_bus_req = 1'b1; boot_bus_io = 1'b0; boot_bus_we = 1'b0; boot_bus_addr = 16'h0000;
        #1;
        if (boot_bus_ready)
            $fatal(1, "ROM ready too early");
        tick;
        if (!boot_bus_ready || boot_bus_rdata !== 8'h76)
            $fatal(1, "ROM read: ready=%b data=%h", boot_bus_ready, boot_bus_rdata);
        boot_bus_req = 1'b0; tick;

        // 2. Unmapped 1000-3FFF returns FF immediately
        boot_bus_req = 1'b1; boot_bus_addr = 16'h2345;
        #1;
        if (!boot_bus_ready || boot_bus_rdata !== 8'hff)
            $fatal(1, "Unmapped read: ready=%b data=%h", boot_bus_ready, boot_bus_rdata);
        boot_bus_req = 1'b0; tick;

        // 3. Bank 5 write at 4123 -> fabric 014123
        boot_bus_req = 1'b1; boot_bus_we = 1'b1; boot_bus_addr = 16'h4123; boot_bus_wdata = 8'haa;
        #1;
        if (!boot_bus_ready || boot_mem_addr !== 22'h014123)
            $fatal(1, "Bank 5 write: ready=%b addr=%h", boot_bus_ready, boot_mem_addr);
        tick;
        boot_bus_req = 1'b0; tick;

        // 4. Loader RAM read at 6005 -> fabric 040005
        boot_bus_req = 1'b1; boot_bus_we = 1'b0; boot_bus_addr = 16'h6005;
        #1;
        if (boot_mem_addr !== 22'h040005)
            $fatal(1, "Loader RAM addr: %h", boot_mem_addr);
        tick;
        if (!boot_bus_ready || boot_bus_rdata !== (8'h05 ^ 8'h3c))
            $fatal(1, "Loader RAM read: ready=%b data=%h", boot_bus_ready, boot_bus_rdata);
        boot_bus_req = 1'b0; tick;

        // 5. Legacy D0h-D5h ports are now unmapped and return FFh immediately
        boot_bus_req = 1'b1; boot_bus_io = 1'b1; boot_bus_we = 1'b0; boot_bus_addr = 16'ha5d5;
        #1;
        if (!boot_bus_ready || boot_bus_rdata !== 8'hff)
            $fatal(1, "Legacy D5h should be unmapped: ready=%b data=%h", boot_bus_ready, boot_bus_rdata);

        // 6. Every loader register forwards its own wait and response.
        for (port_number = 'hd6; port_number <= 'hf0; port_number = port_number + 1) begin
            if (port_number == 'hdf) begin
                boot_bus_addr = 16'ha5df;
                #1;
                if (boot_bus_ready !== 1'b1 || boot_bus_rdata !== 8'hff)
                    $fatal(1, "DFh should remain unmapped");
            end else begin
                boot_bus_addr = {8'ha5, port_number[7:0]};
                loader_regs_ready = 1'b0;
                #1;
                if (boot_bus_ready !== 1'b0 || boot_mem_req !== 1'b0)
                    $fatal(1, "Loader IO port %h did not wait for the registers", boot_bus_addr);
                loader_regs_ready = 1'b1;
                #1;
                if (boot_bus_ready !== 1'b1 || boot_bus_rdata !== loader_regs_rdata)
                    $fatal(1, "Loader IO port %h did not forward the response", boot_bus_addr);
            end
        end

        // 7. EPCS4 ASMI ports F1h (ctrl) and F8h (fast SPI data) route to epcs_asmi_bridge.
        boot_bus_addr = 16'ha5f1;
        epcs_ready = 1'b0;
        #1;
        if (boot_bus_ready !== 1'b0 || boot_mem_req !== 1'b0)
            $fatal(1, "EPCS IO port F1h did not wait for epcs_ready");
        epcs_ready = 1'b1;
        #1;
        if (boot_bus_ready !== 1'b1 || boot_bus_rdata !== epcs_rdata)
            $fatal(1, "EPCS IO port F1h did not forward epcs_rdata");

        boot_bus_addr = 16'ha5f8;
        epcs_ready = 1'b0;
        #1;
        if (boot_bus_ready !== 1'b0 || boot_mem_req !== 1'b0)
            $fatal(1, "EPCS IO port F8h did not wait for epcs_ready");
        epcs_ready = 1'b1;
        #1;
        if (boot_bus_ready !== 1'b1 || boot_bus_rdata !== epcs_rdata)
            $fatal(1, "EPCS IO port F8h did not forward epcs_rdata");

        // 8. Raw SPI bridge ports F2h and F3h route to spi_bridge.
        for (port_number = 'hf2; port_number <= 'hf3; port_number = port_number + 1) begin
            boot_bus_addr = {8'ha5, port_number[7:0]};
            spi_bridge_ready = 1'b0;
            #1;
            if (boot_bus_ready !== 1'b0 || boot_mem_req !== 1'b0)
                $fatal(1, "SPI IO port %h did not wait for spi_bridge_ready", boot_bus_addr);
            spi_bridge_ready = 1'b1;
            #1;
            if (boot_bus_ready !== 1'b1 || boot_bus_rdata !== spi_bridge_rdata)
                $fatal(1, "SPI IO port %h did not forward spi_bridge_rdata", boot_bus_addr);
        end

        // 9. Phase 3.3 snapshot readback ports F4h-F7h route to loader_regs.
        for (port_number = 'hf4; port_number <= 'hf7; port_number = port_number + 1) begin
            boot_bus_addr = {8'ha5, port_number[7:0]};
            loader_regs_ready = 1'b0;
            #1;
            if (boot_bus_ready !== 1'b0 || boot_mem_req !== 1'b0)
                $fatal(1, "Snap IO port %h did not wait for loader_regs_ready", boot_bus_addr);
            loader_regs_ready = 1'b1;
            #1;
            if (boot_bus_ready !== 1'b1 || boot_bus_rdata !== loader_regs_rdata)
                $fatal(1, "Snap IO port %h did not forward loader_regs_rdata", boot_bus_addr);
        end

        // 10. Phase 3.5/4 version, commit hash & custom joystick remap ports F9h-FDh route to loader_regs.
        for (port_number = 'hf9; port_number <= 'hfd; port_number = port_number + 1) begin
            boot_bus_addr = {8'ha5, port_number[7:0]};
            loader_regs_ready = 1'b0;
            #1;
            if (boot_bus_ready !== 1'b0 || boot_mem_req !== 1'b0)
                $fatal(1, "Ver/Joy IO port %h did not wait for loader_regs_ready", boot_bus_addr);
            loader_regs_ready = 1'b1;
            #1;
            if (boot_bus_ready !== 1'b1 || boot_bus_rdata !== loader_regs_rdata)
                $fatal(1, "Ver/Joy IO port %h did not forward loader_regs_rdata", boot_bus_addr);
        end

        boot_bus_addr = 16'ha5fe;
        #1;
        if (boot_bus_ready !== 1'b1 || boot_bus_rdata !== 8'hff)
            $fatal(1, "FEh should remain unmapped");
        boot_overlay = 1'b0;
        boot_bus_addr = 16'ha5de;
        #1;
        if (boot_bus_ready !== 1'b0 || boot_bus_rdata !== 8'hff)
            $fatal(1, "Loader IO answered outside the boot overlay");
        boot_bus_addr = 16'ha5f1;
        #1;
        if (boot_bus_ready !== 1'b0 || boot_bus_rdata !== 8'hff)
            $fatal(1, "EPCS IO answered outside the boot overlay");
        boot_bus_addr = 16'ha5f2;
        #1;
        if (boot_bus_ready !== 1'b0 || boot_bus_rdata !== 8'hff)
            $fatal(1, "SPI IO answered outside the boot overlay");

        $display("PASS boot_bus_adapter: ROM, unmapped, bank5, loader RAM, loader, EPCS and SPI IO routing");
        $finish;
    end
endmodule
