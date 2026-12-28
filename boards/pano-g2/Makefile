# Pano Logic G2 demo, for ISE 14.7. First:  source /opt/Xilinx/14.7/ISE_DS/settings64.sh
#
#   make             Rev B (XC6SLX150)
#   make REV=c       Rev C (XC6SLX100)
#   make sources     only prepare build/, needs no ISE
#   make prog        load into the FPGA's memory over JTAG. The flash is not touched.

TARGET = usb_hid_host_demo
REV   ?= b
PLACE ?= 2
CABLE ?= jtaghs2

ifeq ($(REV),c)
  PART = xc6slx100-fgg484-3
else
  PART = xc6slx150-fgg484-2
endif

RTL   = ../../rtl
SERV  = ../../third_party/serv/rtl
BUILD = build

CORE   = $(filter-out %/serv_synth_wrapper.v,$(sort $(wildcard $(SERV)/*.v))) \
         $(filter-out %/usb_hid_host_v1.v,$(sort $(wildcard $(RTL)/*.v)))
BOARD  = top.v usb3300.v report_text.v
INPUTS = $(addprefix $(BUILD)/,usb_core.v $(BOARD) usb_fw.init pano_g2.ucf)

all: $(BUILD)/$(TARGET).bit

sources: $(INPUTS)

# ISE 14.7 does not take $$clog2 the way the core uses it. So it gets a copy of the core in one
# file, with plain comparisons in its place, and without the ROM of the unused MINIMAL=1 engine.
$(BUILD)/usb_core.v: $(CORE) clog2.vh
	mkdir -p $(BUILD)
	( echo '`define INIT_BRAM_HEX'; cat clog2.vh; \
	  for f in $(CORE); do cat $$f; echo; done | \
	  sed -e 's/\$$clog2(/`CLOG2(/g' -e '/initial \$$readmemh(ROM_HEX, mem);/d' \
	      -e 's/\$$readmemh(INIT_HEX, mem);/$$readmemh("usb_fw.init", mem);/' ) > $@

$(BUILD)/usb_fw.init: $(RTL)/usb_hid_host_fw.hex
	mkdir -p $(BUILD)
	cp $< $@

$(BUILD)/%.v: %.v
	mkdir -p $(BUILD)
	cp $< $@

$(BUILD)/pano_g2.ucf: pano_g2.ucf
	mkdir -p $(BUILD)
	cp $< $@

$(BUILD)/$(TARGET).bit: $(INPUTS)
	cd $(BUILD) && printf 'verilog work "%s"\n' usb_core.v $(BOARD) > design.prj
	cd $(BUILD) && printf 'run\n-ifn design.prj\n-top top\n-ifmt MIXED\n-opt_mode SPEED\n-register_balancing yes\n-ofn design.ngc\n-p $(PART)\n' > design.xst
	cd $(BUILD) && xst -ifn design.xst -ofn design.syr
	cd $(BUILD) && ngdbuild -p $(PART) -uc pano_g2.ucf design.ngc design.ngd
	cd $(BUILD) && map -ol high -w -t $(PLACE) -p $(PART) -o design_map.ncd design.ngd design.pcf
	cd $(BUILD) && par -ol high -w design_map.ncd design.ncd design.pcf
	cd $(BUILD) && trce -v 3 design.ncd -o design.twr design.pcf
	cd $(BUILD) && grep 'Timing errors: 0 ' design.twr
	cd $(BUILD) && bitgen -w design.ncd $(TARGET).bit

prog: $(BUILD)/$(TARGET).bit
	xc3sprog -c $(CABLE) $<

clean:
	rm -rf $(BUILD)

.PHONY: all sources prog clean
