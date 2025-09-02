
import telnetlib
import time

def find_mac_on_huawei_switch(host, username, password, mac_address):
    try:
        tn = telnetlib.Telnet(host)
        time.sleep(1) # Give some time for the prompt to appear
        output = tn.read_until(b"Username:", timeout=5).decode("ascii")
        print(f"Output after connection: {output}")
        tn.write(username.encode("ascii") + b"\n")
        time.sleep(1)
        output = tn.read_until(b"Password:", timeout=5).decode("ascii")
        print(f"Output after username: {output}")
        tn.write(password.encode("ascii") + b"\n")
        time.sleep(1)

        # Wait for the prompt to appear (e.g., <Huawei> or [Huawei])
        output = tn.read_until(b">", timeout=5).decode("ascii") # Assuming prompt ends with >
        print(f"Output after password: {output}")

        command = f"display mac-address {mac_address}\n"
        tn.write(command.encode("ascii"))
        time.sleep(2) # Give more time for command execution

        output = tn.read_until(b">", timeout=10).decode("ascii") # Read until prompt appears again
        tn.close()

        vlan = "N/A"
        port = "N/A"

        # Parse the output to find VLAN and Port
        # Huawei output for display mac-address is usually like:
        # MAC Address    VLAN ID    Port
        # 0011-2233-4455 10         GigabitEthernet0/0/1
        for line in output.splitlines():
            if mac_address.replace(":", "").replace("-", "").lower() in line.replace(":", "").replace("-", "").lower():
                parts = line.split()
                # Look for VLAN ID (usually a number) and Port (usually an interface name)
                # This parsing might need to be more robust depending on actual switch output
                for i, part in enumerate(parts):
                    if part.isdigit() and i + 1 < len(parts): # Check if it's a number (VLAN ID)
                        vlan = part
                        port = parts[i+1] # Next part should be the port
                        break
                break

        return vlan, port, output

    except Exception as e:
        return "Error", str(e), ""

if __name__ == "__main__":
    # Placeholder values for testing. Replace with actual switch details for real usage.
    host = "192.168.1.1"  # Replace with your switch IP
    username = "admin"    # Replace with your Telnet username
    password = "password" # Replace with your Telnet password
    mac_address = "00-11-22-33-44-55" # Replace with a MAC address to test

    print(f"Attempting to connect to {host} with username {username} and search for MAC {mac_address}")
    vlan, port, raw_output = find_mac_on_huawei_switch(host, username, password, mac_address)

    if vlan != "Error":
        print(f"MAC Address {mac_address} found on VLAN: {vlan}, Port: {port}")
        print("\nRaw Output:\n", raw_output)
    else:
        print(f"Error: {port}")



