`timescale 1ns/1ps
module next_tilemap_tb;
    reg clk=0, rst_n=0, run=0, pause=0, we=0, start=0, picture=0;
    reg accept=0, valid=0, ink=0;
    reg [7:0] nr, value, row, x;
    reg [15:0] data;
    wire req, idle, present, above;
    wire opaque = present && (above || !ink);
    wire [21:0] addr;
    wire [7:0] rgb, readback;
    next_tilemap dut(clk,rst_n,run,pause,we,nr,value,nr,readback,
                     start,picture,row,x,1'b1,req,addr,accept,valid,data,idle,present,above,rgb);
    always #5 clk = !clk;
    task write_nr(input [7:0] r, input [7:0] d);
        begin
            nr=r; value=d; we=1; @(negedge clk); we=0;
        end
    endtask
    task line(input [7:0] y, input enable);
        begin
            start=1; row=y; picture=enable; @(negedge clk); start=0;
        end
    endtask
    task respond(input [21:0] expected, input [15:0] word_in);
        begin
            while (!req) @(negedge clk);
            repeat(2) @(negedge clk);
            if (!req || addr !== expected) $fatal(1,"expected %h, got %h",expected,addr);
            accept=1; @(negedge clk); accept=0;
            repeat(4) @(negedge clk);
            data=word_in; valid=1; @(negedge clk); valid=0;
        end
    endtask
    task check(input [7:0] col, input [8:0] expected);
        begin
            x=col; repeat(10) @(negedge clk);
            if (opaque !== expected[8] || (opaque && rgb !== expected[7:0]))
                $fatal(1,"screen x=%d expected=%h got %b %h",col,expected,opaque,rgb);
        end
    endtask
    integer i;
    initial begin
        #250000;
        $fatal(1,"timeout");
    end
    initial begin
        repeat(3) @(negedge clk);
        rst_n=1; repeat(514) @(negedge clk);
        run=1;
        line(0,1);
        if(!idle || opaque) $fatal(1,"enabled at reset");
        write_nr('h6e,'h9c); write_nr('h6f,'h3f);
        write_nr('h2f,1); write_nr('h30,31); write_nr('h31,223);
        write_nr('h6c,'h2c); write_nr('h6b,'ha1);
        line(0,1);
        for (i=0;i<33;i=i+1) begin
            // Source starts at (319,255). Map and patterns wrap independently.
            if(!i) respond('h1c0fe,'h08ee);
            else respond('h1c0d8+((i-1)/2)*2,'h0808);
            respond('h14000,'h3412);
            respond('h14002,'h7f56);
        end
        if(!idle) $fatal(1,"row still active");
        line(1,0);
        check(0,'h121); check(1,0); check(2,'h127); check(8,'h121);
        check(255,'h122);
        // Second palette, extended tile 257, map in bank 5, patterns in 7.
        write_nr('h2f,0); write_nr('h30,0); write_nr('h31,0);
        write_nr('h6e,'h00); write_nr('h6f,'h80);
        write_nr('h43,'h70); write_nr('h40,'h21);
        write_nr('h44,'h9c); write_nr('h44,1);
        nr='h40; #1; if(readback!==8'h22) $fatal(1,"palette index");
        write_nr('h6b,'h92);
        line(0,1);
        for (i=0;i<33;i=i+1) begin
            respond('h14148+i*2,'h2101);
            respond('h1c020,'h1111);
            respond('h1c022,'h1111);
        end
        line(1,0);
        check(0,'h19c); ink=1; check(0,0); ink=0;
        // Compact text with an odd glyph row and global colour key.
        write_nr('h6b,'ha9); write_nr('h6c,'h12); write_nr('h14,'h12);
        line(1,1);
        for (i=0;i<33;i=i+1) begin
            respond('h140a4+(i/2)*2,'h0202);
            respond('h1c010,'h8000);
        end
        line(2,0); check(0,'h113); check(1,0);
        // Pause between command and return. The stale word must drain.
        line(3,1); wait(req); @(negedge clk); accept=1; @(negedge clk); accept=0;
        pause=1; @(negedge clk);
        if(idle || opaque) $fatal(1,"lost accepted request on pause");
        valid=1; @(negedge clk); valid=0; pause=0;
        if(!idle) $fatal(1,"reply did not drain");
        line(4,1); wait(req); @(negedge clk);
        line(5,1); check(0,0);
        if(!idle) $fatal(1,"late row was not discarded");
        $display("PASS tilemap: fine scroll, map and pattern wrap, mirrors, text, priority, keys, drain and underrun");
        $finish;
    end
endmodule
